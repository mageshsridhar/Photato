import CoreGraphics
import CoreText
import PhotatoCore
import SwiftUI

/// SwiftUI `Shape` adapter for `PhotatoCore.RibbonIcon` so live preview and CoreGraphics export share identical geometry.
nonisolated struct RibbonIconShape: Shape {
    let icon: RibbonIcon

    func path(in rect: CGRect) -> Path {
        Path(icon.path(in: rect))
    }
}

extension RGBAColor {
    var swiftUIColor: Color {
        Color(.sRGB, red: Double(red), green: Double(green), blue: Double(blue), opacity: Double(alpha))
    }
}

/// Cached Geist cap-height ratios so live framing never allocates `CTFont` objects per frame.
nonisolated private enum RibbonFontMetrics {
    static let mediumCapRatio: CGFloat = CTFontGetCapHeight(RibbonFont.ctFont(size: 100, semibold: false)) / 100.0
    static let semiboldCapRatio: CGFloat = CTFontGetCapHeight(RibbonFont.ctFont(size: 100, semibold: true)) / 100.0

    static func capHeight(fontSize: CGFloat, semibold: Bool) -> CGFloat {
        fontSize * (semibold ? semiboldCapRatio : mediumCapRatio)
    }
}

/// Interactive locked 3:4 mat preview with 1:1 drag/pinch crop and exact two-group optical Ribbon.
struct RibbonPreviewView: View {
    let image: CGImage
    let metadata: PhotoMetadata
    let mat: MatStyle
    @Binding var crop: CropState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isInteracting = false
    @State private var dragStartCrop: CropState?
    @State private var pinchStartZoom: Double?

    var body: some View {
        let palette = MatPalette.palette(for: mat)

        GeometryReader { proxy in
            let canvasSize = proxy.size
            let layout = FrameLayout.make(canvasSize: canvasSize)
            let scale = canvasSize.width / 1080.0

            ZStack(alignment: .topLeading) {
                // Mat surface
                palette.background.swiftUIColor

                // Interactive aspect-fill cropped photo viewport
                photoViewport(layout: layout, palette: palette)
                    .offset(x: layout.photoRect.minX, y: layout.photoRect.minY)

                // Exact two-group single-line Ribbon centered vertically in the bottom band (Equatable: skipped during crop drags)
                RibbonBandView(metadata: metadata, palette: palette, scale: scale)
                    .equatable()
                    .frame(width: layout.ribbonRect.width, height: layout.ribbonRect.height)
                    .offset(x: layout.ribbonRect.minX, y: layout.ribbonRect.minY)
            }
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .background {
                // Cast shadow from a solid rounded rect so CoreAnimation uses a fast hardware shadow path
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(palette.background.swiftUIColor)
                    .shadow(color: .black.opacity(0.16), radius: 16, y: 9)
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: mat)
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
        .accessibilityHint("Drag to reposition crop, or use the zoom slider below.")
        .accessibilityIdentifier("framedPhotoPreview")
    }

    @ViewBuilder
    private func photoViewport(layout: FrameLayout, palette: MatPalette) -> some View {
        let localViewport = CGRect(origin: .zero, size: layout.photoRect.size)
        let imageSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        let drawRect = crop.imageDrawRect(imageSize: imageSize, in: localViewport)

        Color(white: 0.1)
            .frame(width: layout.photoRect.width, height: layout.photoRect.height)
            .overlay(alignment: .topLeading) {
                Image(decorative: image, scale: 1.0)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: drawRect.width, height: drawRect.height)
                    .offset(x: drawRect.minX, y: drawRect.minY)
            }
            .overlay {
                // Subtle rule-of-thirds overlay shown ONLY while actively panning or zooming
                RuleOfThirdsGrid()
                    .stroke(.white.opacity(0.45), lineWidth: 0.75)
                    .overlay(Rectangle().stroke(.white.opacity(0.55), lineWidth: 1))
                    .opacity(isInteracting ? 1 : 0)
                    .animation(.easeOut(duration: PhotatoMotion.quick), value: isInteracting)
            }
            .clipped()
            .overlay(
                Rectangle()
                    .strokeBorder(palette.photoOutline.swiftUIColor, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStartCrop == nil {
                            dragStartCrop = crop
                        }
                        isInteracting = true
                        if let start = dragStartCrop {
                            crop = start.applyingPanDelta(
                                dx: value.translation.width,
                                dy: value.translation.height,
                                imageSize: imageSize,
                                viewportSize: layout.photoRect.size
                            )
                        }
                    }
                    .onEnded { _ in
                        dragStartCrop = nil
                        isInteracting = false
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if pinchStartZoom == nil {
                            pinchStartZoom = crop.zoom
                        }
                        isInteracting = true
                        if let base = pinchStartZoom {
                            crop = CropState(
                                zoom: base * value.magnification,
                                panX: crop.panX,
                                panY: crop.panY
                            ).clamped()
                        }
                    }
                    .onEnded { _ in
                        pinchStartZoom = nil
                        isInteracting = false
                    }
            )
    }

    private var accessibilityDescription: String {
        let parts = [metadata.device, metadata.lens, metadata.aperture, metadata.shutterSpeed, metadata.iso]
            .filter { !$0.isEmpty }
        let metaSummary = parts.isEmpty ? "No EXIF metadata" : parts.joined(separator: ", ")
        return "Framed 3 by 4 photograph on \(mat.displayName) mat. \(metaSummary)."
    }
}

/// Isolated Equatable Ribbon subview so cropping/panning does not re-evaluate text or vector icon layout.
private struct RibbonBandView: View, Equatable {
    let metadata: PhotoMetadata
    let palette: MatPalette
    let scale: CGFloat

    var body: some View {
        let fontSize = max(7.0, 25.5 * scale)
        let iconGap = max(2.5, 9.5 * scale)
        let groupGap = max(6.0, 28.0 * scale)
        let strokeW = max(0.85, 2.35 * scale)

        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // Left Group: Device (auto phone/camera icon) + Lens
            HStack(alignment: .firstTextBaseline, spacing: groupGap) {
                if !metadata.device.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ribbonItem(
                        icon: metadata.resolvedDeviceKind == .phone ? .phone : .camera,
                        text: metadata.device,
                        fontSize: fontSize,
                        iconGap: iconGap,
                        strokeWidth: strokeW,
                        semibold: true,
                        textColor: palette.primaryInk.swiftUIColor,
                        iconColor: palette.primaryInk.swiftUIColor
                    )
                }

                if !metadata.lens.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ribbonItem(
                        icon: .lens,
                        text: metadata.lens,
                        fontSize: fontSize,
                        iconGap: iconGap,
                        strokeWidth: strokeW,
                        semibold: false,
                        textColor: palette.secondaryInk.swiftUIColor,
                        iconColor: palette.secondaryInk.swiftUIColor
                    )
                }
            }

            Spacer(minLength: max(8.0, 28.0 * scale))

            // Right Group: Aperture + Shutter + ISO
            HStack(alignment: .firstTextBaseline, spacing: groupGap) {
                if !metadata.aperture.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ribbonItem(
                        icon: .aperture,
                        text: metadata.aperture,
                        fontSize: fontSize,
                        iconGap: iconGap,
                        strokeWidth: strokeW,
                        semibold: false,
                        textColor: palette.primaryInk.swiftUIColor,
                        iconColor: palette.secondaryInk.swiftUIColor
                    )
                }

                if !metadata.shutterSpeed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ribbonItem(
                        icon: .shutter,
                        text: metadata.shutterSpeed,
                        fontSize: fontSize,
                        iconGap: iconGap,
                        strokeWidth: strokeW,
                        semibold: false,
                        textColor: palette.primaryInk.swiftUIColor,
                        iconColor: palette.secondaryInk.swiftUIColor
                    )
                }

                if !metadata.iso.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ribbonItem(
                        icon: .iso,
                        text: metadata.iso,
                        fontSize: fontSize,
                        iconGap: iconGap,
                        strokeWidth: strokeW,
                        semibold: false,
                        textColor: palette.primaryInk.swiftUIColor,
                        iconColor: palette.secondaryInk.swiftUIColor
                    )
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.62)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func ribbonItem(
        icon: RibbonIcon,
        text: String,
        fontSize: CGFloat,
        iconGap: CGFloat,
        strokeWidth: CGFloat,
        semibold: Bool,
        textColor: Color,
        iconColor: Color
    ) -> some View {
        let iconSize = icon.opticalSize(forFontSize: fontSize)
        let capHeight = RibbonFontMetrics.capHeight(fontSize: fontSize, semibold: semibold)
        return HStack(alignment: .firstTextBaseline, spacing: iconGap) {
            RibbonIconShape(icon: icon)
                .stroke(iconColor, style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
                .frame(width: iconSize.width, height: iconSize.height)
                .alignmentGuide(.firstTextBaseline) { d in
                    icon == .camera ? d[.bottom] : d[VerticalAlignment.center] + capHeight / 2
                }

            Text(text)
                .font(.custom(RibbonFont.postScriptName(semibold: semibold), fixedSize: fontSize))
                .tracking(semibold ? -0.015 * fontSize : 0)
                .monospacedDigit()
                .foregroundStyle(textColor)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

nonisolated private struct RuleOfThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in [1.0 / 3.0, 2.0 / 3.0] {
            let x = rect.minX + rect.width * step
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))

            let y = rect.minY + rect.height * step
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

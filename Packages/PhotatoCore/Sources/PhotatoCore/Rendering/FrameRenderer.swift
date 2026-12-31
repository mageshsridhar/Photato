import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum FrameRendererError: Error, Equatable, Sendable {
    case contextCreationFailed
    case imageCreationFailed
    case jpegEncodingFailed
}

/// Renders the locked Photato 3:4 mat + cropped photo + two-group Ribbon using CoreGraphics + CoreText.
/// Always outputs in `sRGB` so Display P3 camera photos stay vibrant and color-accurate on Instagram.
public enum FrameRenderer {
    public static func renderCGImage(
        image: CGImage,
        metadata: PhotoMetadata,
        crop: CropState,
        mat: MatStyle,
        canvasSize: CGSize
    ) throws -> CGImage {
        let width = max(1, Int(canvasSize.width.rounded()))
        let height = max(1, Int(canvasSize.height.rounded()))
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw FrameRendererError.contextCreationFailed
        }

        let size = CGSize(width: CGFloat(width), height: CGFloat(height))
        let layout = FrameLayout.make(canvasSize: size)
        let palette = MatPalette.palette(for: mat)
        let scale = size.width / 1080.0

        // 1. Fill mat background
        ctx.setFillColor(palette.background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))

        // 2. Draw aspect-fill cropped photo inside photoRect (converting top-down layout rect to CG bottom-up)
        let cgPhotoRect = flipRect(layout.photoRect, canvasHeight: size.height)
        ctx.saveGState()
        ctx.clip(to: cgPhotoRect)
        ctx.interpolationQuality = .high

        let imageSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
        let topDownDrawRect = crop.imageDrawRect(imageSize: imageSize, in: layout.photoRect)
        let cgDrawRect = flipRect(topDownDrawRect, canvasHeight: size.height)
        ctx.draw(image, in: cgDrawRect)
        ctx.restoreGState()

        // 3. Subtle 1px inset photo outline (pure black/white 10% alpha)
        ctx.saveGState()
        let lineWidth = max(1.0, 1.0 * scale)
        ctx.setStrokeColor(palette.photoOutline.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.stroke(cgPhotoRect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
        ctx.restoreGState()

        // 4. Draw vertically centered two-group Ribbon aligned flush to photoRect edges
        drawRibbon(
            in: ctx,
            ribbonRectTopDown: layout.ribbonRect,
            canvasHeight: size.height,
            metadata: metadata,
            palette: palette,
            scale: scale
        )

        guard let output = ctx.makeImage() else {
            throw FrameRendererError.imageCreationFailed
        }
        return output
    }

    public static func exportJPEG(
        image: CGImage,
        metadata: PhotoMetadata,
        crop: CropState,
        mat: MatStyle,
        spec: ExportSpec = .instagramPortrait
    ) throws -> Data {
        let rendered = try renderCGImage(
            image: image,
            metadata: metadata,
            crop: crop,
            mat: mat,
            canvasSize: CGSize(width: spec.pixelWidth, height: spec.pixelHeight)
        )

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw FrameRendererError.jpegEncodingFailed
        }

        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: spec.jpegQuality,
            kCGImageDestinationOptimizeColorForSharing: true
        ]
        CGImageDestinationAddImage(dest, rendered, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw FrameRendererError.jpegEncodingFailed
        }
        return data as Data
    }

    // MARK: - Two-Group Optical Ribbon Drawing

    private struct RibbonEntry {
        let icon: RibbonIcon
        let text: String
        let isSemibold: Bool
        let textColor: CGColor
        let iconColor: CGColor
    }

    private static func drawRibbon(
        in ctx: CGContext,
        ribbonRectTopDown: CGRect,
        canvasHeight: CGFloat,
        metadata: PhotoMetadata,
        palette: MatPalette,
        scale: CGFloat
    ) {
        let primary = palette.primaryInk.cgColor
        let secondary = palette.secondaryInk.cgColor

        var leftEntries: [RibbonEntry] = []
        let deviceText = metadata.device.trimmingCharacters(in: .whitespacesAndNewlines)
        if !deviceText.isEmpty {
            let icon: RibbonIcon = metadata.resolvedDeviceKind == .phone ? .phone : .camera
            leftEntries.append(RibbonEntry(icon: icon, text: deviceText, isSemibold: true, textColor: primary, iconColor: primary))
        }
        let lensText = metadata.lens.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lensText.isEmpty {
            leftEntries.append(RibbonEntry(icon: .lens, text: lensText, isSemibold: false, textColor: secondary, iconColor: secondary))
        }

        var rightEntries: [RibbonEntry] = []
        let apertureText = metadata.aperture.trimmingCharacters(in: .whitespacesAndNewlines)
        if !apertureText.isEmpty {
            rightEntries.append(RibbonEntry(icon: .aperture, text: apertureText, isSemibold: false, textColor: primary, iconColor: secondary))
        }
        let shutterText = metadata.shutterSpeed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !shutterText.isEmpty {
            rightEntries.append(RibbonEntry(icon: .shutter, text: shutterText, isSemibold: false, textColor: primary, iconColor: secondary))
        }
        let isoText = metadata.iso.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isoText.isEmpty {
            rightEntries.append(RibbonEntry(icon: .iso, text: isoText, isSemibold: false, textColor: primary, iconColor: secondary))
        }

        guard !leftEntries.isEmpty || !rightEntries.isEmpty else { return }

        let baseFontSize: CGFloat = 25.5 * scale
        let baseIconGap: CGFloat = 9.5 * scale
        let baseGroupGap: CGFloat = 28.0 * scale
        let minCenterGap: CGFloat = 28.0 * scale

        func measureWidth(_ entry: RibbonEntry, fontSize: CGFloat, iconGap: CGFloat) -> CGFloat {
            let line = makeCTLine(text: entry.text, fontSize: fontSize, semibold: entry.isSemibold, color: entry.textColor)
            let textW = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let iconW = entry.icon.opticalSize(forFontSize: fontSize).width
            return iconW + iconGap + textW
        }

        let leftWidths = leftEntries.map { measureWidth($0, fontSize: baseFontSize, iconGap: baseIconGap) }
        let rightWidths = rightEntries.map { measureWidth($0, fontSize: baseFontSize, iconGap: baseIconGap) }

        let resolved = RibbonLayout.resolve(
            availableWidth: ribbonRectTopDown.width,
            leftItemWidths: leftWidths,
            rightItemWidths: rightWidths,
            baseGroupGap: baseGroupGap,
            minCenterGap: minCenterGap
        )

        let fontSize = baseFontSize * resolved.scale
        let iconGap = baseIconGap * resolved.scale
        let strokeWidth = max(1.0, 2.35 * scale * resolved.scale)

        // Vertical optical center inside the bottom Ribbon band (in top-down coordinates)
        let midYTopDown = ribbonRectTopDown.midY

        func drawGroup(_ entries: [RibbonEntry], offsets: [CGFloat]) {
            for (entry, xOffset) in zip(entries, offsets) {
                let x = ribbonRectTopDown.minX + xOffset
                let iconSize = entry.icon.opticalSize(forFontSize: fontSize)
                let iconRectTopDown = CGRect(
                    x: x,
                    y: midYTopDown - iconSize.height / 2,
                    width: iconSize.width,
                    height: iconSize.height
                )

                // Draw vector icon in flipped top-down coordinates
                ctx.saveGState()
                ctx.translateBy(x: 0, y: canvasHeight)
                ctx.scaleBy(x: 1, y: -1)
                let iconPath = entry.icon.path(in: iconRectTopDown)
                ctx.addPath(iconPath)
                ctx.setStrokeColor(entry.iconColor)
                ctx.setLineWidth(strokeWidth)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.strokePath()
                ctx.restoreGState()

                // Draw CoreText glyph run (native CG bottom-up coordinates, centered on cap-height)
                let line = makeCTLine(text: entry.text, fontSize: fontSize, semibold: entry.isSemibold, color: entry.textColor)
                let font = makeSystemFont(size: fontSize, semibold: entry.isSemibold)
                let capHeight = CTFontGetCapHeight(font)
                let cgMidY = canvasHeight - midYTopDown
                let baselineY = cgMidY - capHeight / 2

                ctx.saveGState()
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: x + iconSize.width + iconGap, y: baselineY)
                CTLineDraw(line, ctx)
                ctx.restoreGState()
            }
        }

        drawGroup(leftEntries, offsets: resolved.leftPositions)
        drawGroup(rightEntries, offsets: resolved.rightPositions)
    }

    private static func makeSystemFont(size: CGFloat, semibold: Bool) -> CTFont {
        let uiType: CTFontUIFontType = semibold ? .emphasizedSystem : .system
        let base = CTFontCreateUIFontForLanguage(uiType, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)

        // Enable tabular figures so exposure specs align cleanly
        let featureSettings: [[CFString: Any]] = [[
            kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
            kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector
        ]]
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFeatureSettingsAttribute: featureSettings
        ] as CFDictionary)
        return CTFontCreateCopyWithAttributes(base, size, nil, descriptor)
    }

    private static func makeCTLine(text: String, fontSize: CGFloat, semibold: Bool, color: CGColor) -> CTLine {
        let font = makeSystemFont(size: fontSize, semibold: semibold)
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        if semibold {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = -0.015 * fontSize
        }
        let attributed = NSAttributedString(string: text, attributes: attrs)
        return CTLineCreateWithAttributedString(attributed)
    }

    private static func flipRect(_ rect: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: canvasHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}

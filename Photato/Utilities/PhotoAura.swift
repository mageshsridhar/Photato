import CoreGraphics
import Foundation
import ImageIO
import SwiftUI

/// Extracted two-tone ambient aura colors for a photograph so the studio & gallery glow softly with its palette.
nonisolated struct PhotoAuraPalette: Equatable, Sendable {
    let primary: RGBColor
    let secondary: RGBColor

    struct RGBColor: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double

        var swiftUIColor: Color {
            Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
        }
    }

    static let neutralWarm = PhotoAuraPalette(
        primary: RGBColor(red: 0.82, green: 0.72, blue: 0.62),
        secondary: RGBColor(red: 0.44, green: 0.50, blue: 0.58)
    )

    /// Fast 16×16 downsample extraction off the main actor (runs in <1ms).
    nonisolated static func extract(from image: CGImage) -> PhotoAuraPalette {
        let sampleSize = 16
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)

        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .neutralWarm
        }

        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        // Sample upper-middle (sky/highlight) and lower-middle (shadow/body) regions separately for a rich 2-tone wash.
        let top = vibrantRegionColor(pixels: pixels, size: sampleSize, yRange: 1..<9)
        let bottom = vibrantRegionColor(pixels: pixels, size: sampleSize, yRange: 8..<15)
        return PhotoAuraPalette(primary: top, secondary: bottom)
    }

    nonisolated static func extract(fromFileURL url: URL) -> PhotoAuraPalette? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 32,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return extract(from: thumb)
    }

    nonisolated private static func vibrantRegionColor(
        pixels: [UInt8],
        size: Int,
        yRange: Range<Int>
    ) -> RGBColor {
        var sumR = 0.0
        var sumG = 0.0
        var sumB = 0.0
        var totalWeight = 0.0

        for y in yRange {
            for x in 2..<(size - 2) {
                let idx = (y * size + x) * 4
                let r = Double(pixels[idx]) / 255.0
                let g = Double(pixels[idx + 1]) / 255.0
                let b = Double(pixels[idx + 2]) / 255.0

                // Skip pure white mat border pixels (thumbnails include the white mat!)
                let maxC = max(r, max(g, b))
                let minC = min(r, min(g, b))
                let chroma = maxC - minC
                if minC > 0.92 && chroma < 0.05 { continue }

                // Strongly favor expressive chroma so opposite dark/neutral regions don't cancel the photo's signature hue into gray
                let weight = 0.08 + pow(chroma, 2.2) * 8.0
                sumR += r * weight
                sumG += g * weight
                sumB += b * weight
                totalWeight += weight
            }
        }

        guard totalWeight > 0 else {
            return PhotoAuraPalette.neutralWarm.primary
        }

        let r = sumR / totalWeight
        let g = sumG / totalWeight
        let b = sumB / totalWeight

        // Gently lift chroma (1.28x around luminance) so the ambient glow feels alive yet refined
        let lum = 0.299 * r + 0.587 * g + 0.114 * b
        let boost = 1.28
        return RGBColor(
            red: min(max(lum + (r - lum) * boost, 0.06), 0.95),
            green: min(max(lum + (g - lum) * boost, 0.06), 0.95),
            blue: min(max(lum + (b - lum) * boost, 0.06), 0.95)
        )
    }
}

/// Shared motion scale so every transition across Photato feels cohesive and passes motion audits cleanly.
enum PhotatoMotion {
    static let quick: Double = 0.14
    static let standard: Double = 0.24
    static let expressive: Double = 0.36

    static func spring(reduceMotion: Bool, expressive: Bool = false) -> Animation {
        if reduceMotion {
            return .easeOut(duration: quick)
        }
        return .snappy(duration: expressive ? Self.expressive : Self.standard, extraBounce: 0)
    }
}

/// Reusable centered Liquid Glass HUD shown while loading or framing multiple photographs.
struct ImportProgressOverlay: View {
    let message: String
    let fraction: Double?

    var body: some View {
        ZStack {
            Color.black.opacity(0.14)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                if let fraction {
                    ProgressView(value: fraction, total: 1.0)
                        .progressViewStyle(.linear)
                        .frame(width: 180)
                } else {
                    ProgressView()
                }

                Text(message)
                    .font(.subheadline.weight(.medium).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }
}

struct AmbientPhotoAuraBackground: View {
    let palette: PhotoAuraPalette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            (colorScheme == .dark ? Color(white: 0.055) : Color(red: 0.968, green: 0.965, blue: 0.958))

            RadialGradient(
                colors: [
                    palette.primary.swiftUIColor.opacity(colorScheme == .dark ? 0.44 : 0.48),
                    palette.secondary.swiftUIColor.opacity(colorScheme == .dark ? 0.24 : 0.18),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.36),
                startRadius: 20,
                endRadius: 500
            )

            RadialGradient(
                colors: [
                    palette.secondary.swiftUIColor.opacity(colorScheme == .dark ? 0.30 : 0.26),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.82),
                startRadius: 10,
                endRadius: 420
            )
        }
        .drawingGroup()
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

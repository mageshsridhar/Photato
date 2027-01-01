import CoreGraphics
import Foundation

/// Tightly trimmed optical vector icons shared between SwiftUI live Ribbon and CoreGraphics export.
/// Coordinates are authored in top-down Y (matching SwiftUI & flipped CGContext) with zero dead side margins.
public enum RibbonIcon: String, CaseIterable, Sendable {
    case phone
    case camera
    case lens
    case aperture
    case shutter
    case iso

    /// Tight viewBox bounds inside the original 16×16 authoring grid.
    public var viewBox: CGRect {
        switch self {
        case .phone:    CGRect(x: 3.6, y: 1.0, width: 8.8, height: 14.0)
        case .camera:   CGRect(x: 0.6, y: 3.1, width: 14.8, height: 10.8)
        case .lens:     CGRect(x: 1.6, y: 1.6, width: 12.8, height: 12.8)
        case .aperture: CGRect(x: 1.4, y: 1.4, width: 13.2, height: 13.2)
        case .shutter:  CGRect(x: 2.1, y: 1.3, width: 11.8, height: 13.4)
        case .iso:      CGRect(x: 1.6, y: 1.6, width: 12.8, height: 12.8)
        }
    }

    /// Optical width-to-height ratio so every icon shares a consistent visual height without side gaps.
    public var aspectRatio: CGFloat {
        viewBox.width / viewBox.height
    }

    /// Relative height multiplier against the Ribbon font size so narrow/wide glyphs balance optically.
    public var opticalHeightRatio: CGFloat {
        switch self {
        case .phone:    1.14
        case .camera:   1.02
        case .lens:     1.09
        case .aperture: 1.09
        case .shutter:  1.12
        case .iso:      1.04
        }
    }

    public func opticalSize(forFontSize fontSize: CGFloat) -> CGSize {
        let h = fontSize * opticalHeightRatio
        return CGSize(width: h * aspectRatio, height: h)
    }

    /// Builds a `CGPath` fitted cleanly into `rect` (top-down coordinate system).
    public func path(in rect: CGRect) -> CGPath {
        let raw = CGMutablePath()

        switch self {
        case .phone:
            raw.addRoundedRect(in: CGRect(x: 4.3, y: 1.7, width: 7.4, height: 12.6), cornerWidth: 1.7, cornerHeight: 1.7)
            raw.move(to: CGPoint(x: 6.8, y: 3.6))
            raw.addLine(to: CGPoint(x: 9.2, y: 3.6))
            raw.move(to: CGPoint(x: 7.2, y: 12.5))
            raw.addLine(to: CGPoint(x: 8.8, y: 12.5))

        case .camera:
            raw.move(to: CGPoint(x: 2.2, y: 5.4))
            raw.addLine(to: CGPoint(x: 4.3, y: 5.4))
            raw.addLine(to: CGPoint(x: 5.3, y: 3.8))
            raw.addLine(to: CGPoint(x: 10.7, y: 3.8))
            raw.addLine(to: CGPoint(x: 11.7, y: 5.4))
            raw.addLine(to: CGPoint(x: 13.8, y: 5.4))
            raw.addQuadCurve(to: CGPoint(x: 14.8, y: 6.4), control: CGPoint(x: 14.8, y: 5.4))
            raw.addLine(to: CGPoint(x: 14.8, y: 12.2))
            raw.addQuadCurve(to: CGPoint(x: 13.8, y: 13.2), control: CGPoint(x: 14.8, y: 13.2))
            raw.addLine(to: CGPoint(x: 2.2, y: 13.2))
            raw.addQuadCurve(to: CGPoint(x: 1.2, y: 12.2), control: CGPoint(x: 1.2, y: 13.2))
            raw.addLine(to: CGPoint(x: 1.2, y: 6.4))
            raw.addQuadCurve(to: CGPoint(x: 2.2, y: 5.4), control: CGPoint(x: 1.2, y: 5.4))
            raw.closeSubpath()
            raw.addEllipse(in: CGRect(x: 5.8, y: 6.9, width: 4.4, height: 4.4))

        case .lens:
            raw.addEllipse(in: CGRect(x: 2.4, y: 2.4, width: 11.2, height: 11.2))
            raw.addEllipse(in: CGRect(x: 5.7, y: 5.7, width: 4.6, height: 4.6))
            raw.move(to: CGPoint(x: 8.0, y: 2.4))
            raw.addLine(to: CGPoint(x: 8.0, y: 3.7))
            raw.move(to: CGPoint(x: 8.0, y: 12.3))
            raw.addLine(to: CGPoint(x: 8.0, y: 13.6))

        case .aperture:
            raw.addEllipse(in: CGRect(x: 2.2, y: 2.2, width: 11.6, height: 11.6))
            let blades: [(CGPoint, CGPoint)] = [
                (CGPoint(x: 9.5, y: 2.4), CGPoint(x: 6.6, y: 7.5)),
                (CGPoint(x: 13.1, y: 5.4), CGPoint(x: 7.4, y: 5.4)),
                (CGPoint(x: 12.2, y: 12.0), CGPoint(x: 9.3, y: 6.9)),
                (CGPoint(x: 6.5, y: 13.6), CGPoint(x: 9.4, y: 8.5)),
                (CGPoint(x: 2.9, y: 10.6), CGPoint(x: 8.6, y: 10.6)),
                (CGPoint(x: 3.8, y: 4.0), CGPoint(x: 6.7, y: 9.1))
            ]
            for (start, end) in blades {
                raw.move(to: start)
                raw.addLine(to: end)
            }

        case .shutter:
            raw.addEllipse(in: CGRect(x: 2.9, y: 3.7, width: 10.2, height: 10.2))
            raw.move(to: CGPoint(x: 8.0, y: 8.8))
            raw.addLine(to: CGPoint(x: 10.4, y: 6.7))
            raw.move(to: CGPoint(x: 6.4, y: 2.1))
            raw.addLine(to: CGPoint(x: 9.6, y: 2.1))
            raw.move(to: CGPoint(x: 8.0, y: 2.1))
            raw.addLine(to: CGPoint(x: 8.0, y: 3.6))

        case .iso:
            // Classic +/− exposure/ISO sensitivity box
            raw.addRoundedRect(in: CGRect(x: 2.3, y: 2.3, width: 11.4, height: 11.4), cornerWidth: 2.3, cornerHeight: 2.3)
            // Diagonal divider
            raw.move(to: CGPoint(x: 12.8, y: 3.2))
            raw.addLine(to: CGPoint(x: 3.2, y: 12.8))
            // Plus (+) top-left
            raw.move(to: CGPoint(x: 4.4, y: 5.8))
            raw.addLine(to: CGPoint(x: 7.2, y: 5.8))
            raw.move(to: CGPoint(x: 5.8, y: 4.4))
            raw.addLine(to: CGPoint(x: 5.8, y: 7.2))
            // Minus (−) bottom-right
            raw.move(to: CGPoint(x: 8.9, y: 10.4))
            raw.addLine(to: CGPoint(x: 11.5, y: 10.4))
        }

        let vb = viewBox
        let scaleX = rect.width / vb.width
        let scaleY = rect.height / vb.height
        let scale = min(scaleX, scaleY)
        let dx = rect.minX + (rect.width - vb.width * scale) / 2 - vb.minX * scale
        let dy = rect.minY + (rect.height - vb.height * scale) / 2 - vb.minY * scale

        var transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return raw.copy(using: &transform) ?? raw
    }
}

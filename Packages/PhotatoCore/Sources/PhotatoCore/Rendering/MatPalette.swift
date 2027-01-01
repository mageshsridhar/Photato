import CoreGraphics
import Foundation

/// Exact sRGB color components for each mat surface (shared between live SwiftUI and CoreGraphics export).
public struct RGBAColor: Equatable, Hashable, Sendable {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var cgColor: CGColor {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [red, green, blue, alpha])!
    }
}

public struct MatPalette: Equatable, Sendable {
    public let background: RGBAColor
    public let primaryInk: RGBAColor
    public let secondaryInk: RGBAColor
    public let photoOutline: RGBAColor

    public static func palette(for mat: MatStyle) -> MatPalette {
        switch mat {
        case .white:
            MatPalette(
                background: RGBAColor(red: 1.0, green: 1.0, blue: 1.0),
                primaryInk: RGBAColor(red: 17 / 255, green: 17 / 255, blue: 19 / 255),
                secondaryInk: RGBAColor(red: 82 / 255, green: 82 / 255, blue: 87 / 255),
                photoOutline: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.10)
            )
        case .paper:
            MatPalette(
                background: RGBAColor(red: 246 / 255, green: 244 / 255, blue: 239 / 255),
                primaryInk: RGBAColor(red: 28 / 255, green: 27 / 255, blue: 25 / 255),
                secondaryInk: RGBAColor(red: 91 / 255, green: 88 / 255, blue: 81 / 255),
                photoOutline: RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.10)
            )
        case .dark:
            MatPalette(
                background: RGBAColor(red: 17 / 255, green: 17 / 255, blue: 19 / 255),
                primaryInk: RGBAColor(red: 245 / 255, green: 245 / 255, blue: 247 / 255),
                secondaryInk: RGBAColor(red: 168 / 255, green: 168 / 255, blue: 174 / 255),
                photoOutline: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.10)
            )
        }
    }
}

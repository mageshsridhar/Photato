import Foundation

/// Mat surface color for the framed Instagram export.
public enum MatStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case white
    case paper
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .white: "White"
        case .paper: "Paper"
        case .dark: "Dark"
        }
    }
}

/// Export pixel dimensions and encoding target locked to Instagram's optimal 3:4 feed & grid format.
public struct ExportSpec: Equatable, Hashable, Sendable {
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let jpegQuality: Double

    public var aspectRatio: Double {
        Double(pixelWidth) / Double(pixelHeight)
    }

    public init(pixelWidth: Int, pixelHeight: Int, jpegQuality: Double) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.jpegQuality = jpegQuality
    }

    /// Instagram's tallest native feed format and exact 3:4 profile grid ratio (`1080 × 1440`, 92% sRGB JPEG).
    public static let instagramPortrait = ExportSpec(
        pixelWidth: 1080,
        pixelHeight: 1440,
        jpegQuality: 0.92
    )
}

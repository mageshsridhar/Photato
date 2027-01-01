import Foundation

/// Distinguishes smartphone photos from dedicated camera photos for the Ribbon icon.
public enum DeviceKind: String, CaseIterable, Codable, Hashable, Sendable {
    case camera
    case phone
}

/// Cleaned, display-ready EXIF metadata for the locked single-line Ribbon.
public struct PhotoMetadata: Codable, Equatable, Hashable, Sendable {
    public var device: String
    public var lens: String
    public var aperture: String
    public var shutterSpeed: String
    public var iso: String
    public var deviceKindOverride: DeviceKind?

    public init(
        device: String = "",
        lens: String = "",
        aperture: String = "",
        shutterSpeed: String = "",
        iso: String = "",
        deviceKindOverride: DeviceKind? = nil
    ) {
        self.device = device
        self.lens = lens
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.iso = iso
        self.deviceKindOverride = deviceKindOverride
    }

    public var resolvedDeviceKind: DeviceKind {
        deviceKindOverride ?? DeviceClassifier.classify(device)
    }

    public static let empty = PhotoMetadata()
}

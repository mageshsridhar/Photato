import Foundation

/// A non-destructive saved gallery item storing original file reference plus framing/EXIF edits.
public struct FramedPhoto: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var updatedAt: Date
    public let originalFilename: String
    public let thumbnailFilename: String
    public var metadata: PhotoMetadata
    public var crop: CropState
    public var mat: MatStyle

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        originalFilename: String? = nil,
        thumbnailFilename: String? = nil,
        metadata: PhotoMetadata,
        crop: CropState = .identity,
        mat: MatStyle = .white
    ) {
        self.id = id
        let normalizedCreated = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded())
        let normalizedUpdated = Date(timeIntervalSince1970: (updatedAt ?? createdAt).timeIntervalSince1970.rounded())
        self.createdAt = normalizedCreated
        self.updatedAt = normalizedUpdated
        self.originalFilename = originalFilename ?? "\(id.uuidString).dat"
        self.thumbnailFilename = thumbnailFilename ?? "\(id.uuidString).jpg"
        self.metadata = metadata
        self.crop = crop.clamped()
        self.mat = mat
    }
}

/// Versioned disk envelope so future schema changes migrate cleanly without losing saved user photos.
public struct GalleryEnvelope: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public var items: [FramedPhoto]

    public init(schemaVersion: Int = Self.currentSchemaVersion, items: [FramedPhoto]) {
        self.schemaVersion = schemaVersion
        self.items = items
    }
}

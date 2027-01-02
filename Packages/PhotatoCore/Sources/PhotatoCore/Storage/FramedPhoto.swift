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
    public var isPostedToInstagram: Bool?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        originalFilename: String? = nil,
        thumbnailFilename: String? = nil,
        metadata: PhotoMetadata,
        crop: CropState = .identity,
        mat: MatStyle = .white,
        isPostedToInstagram: Bool? = nil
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
        self.isPostedToInstagram = isPostedToInstagram
    }
}

/// A user-named group of framed photos representing an Instagram carousel post or roll.
public struct PhotoPost: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
    public var updatedAt: Date
    public var photoIDs: [UUID]
    public var isPostedToInstagram: Bool?

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        updatedAt: Date? = nil,
        photoIDs: [UUID],
        isPostedToInstagram: Bool? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCreated = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded())
        let normalizedUpdated = Date(timeIntervalSince1970: (updatedAt ?? createdAt).timeIntervalSince1970.rounded())
        self.createdAt = normalizedCreated
        self.updatedAt = normalizedUpdated
        self.photoIDs = photoIDs
        self.isPostedToInstagram = isPostedToInstagram
    }
}

/// Decoded gallery state returned to the app layer.
public struct GalleryCatalog: Equatable, Sendable {
    public var items: [FramedPhoto]
    public var posts: [PhotoPost]

    public init(items: [FramedPhoto] = [], posts: [PhotoPost] = []) {
        self.items = items
        self.posts = posts
    }
}

/// Versioned disk envelope so future schema changes migrate cleanly without losing saved user photos.
public struct GalleryEnvelope: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public let schemaVersion: Int
    public var items: [FramedPhoto]
    public var posts: [PhotoPost]

    public init(
        schemaVersion: Int = Self.currentSchemaVersion,
        items: [FramedPhoto],
        posts: [PhotoPost] = []
    ) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.posts = posts
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case items
        case posts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.items = try container.decodeIfPresent([FramedPhoto].self, forKey: .items) ?? []
        self.posts = try container.decodeIfPresent([PhotoPost].self, forKey: .posts) ?? []
    }
}

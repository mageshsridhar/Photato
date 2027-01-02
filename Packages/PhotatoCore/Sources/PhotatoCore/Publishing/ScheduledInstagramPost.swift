import Foundation

/// Device-local Keychain credentials for a personal Photato Cloudflare Worker scheduler.
public struct SchedulerCredentials: Codable, Equatable, Sendable {
    public var workerURL: String
    public var apiKey: String

    public init(workerURL: String, apiKey: String) {
        self.workerURL = Self.normalizedBaseURL(workerURL)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func normalizedBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}

public struct SchedulerHealthStatus: Codable, Equatable, Sendable {
    public let ok: Bool
    public let instagramConfigured: Bool
    public let b2Configured: Bool
    public let apiBackend: String?

    public init(ok: Bool, instagramConfigured: Bool, b2Configured: Bool, apiBackend: String? = nil) {
        self.ok = ok
        self.instagramConfigured = instagramConfigured
        self.b2Configured = b2Configured
        self.apiBackend = apiBackend
    }
}

public struct ScheduledStagedFile: Codable, Equatable, Hashable, Sendable {
    public let fileId: String
    public let fileName: String

    public init(fileId: String, fileName: String) {
        self.fileId = fileId
        self.fileName = fileName
    }
}

public enum ScheduledPostStatus: String, Codable, Equatable, Hashable, Sendable {
    case scheduled
    case publishing
    case published
    case failed
}

/// Persisted record of a scheduled Instagram Feed post or Carousel managed by the Cloudflare Worker
/// and mirrored in `scheduled/<id>.json` inside the iCloud Drive sync folder.
public struct ScheduledInstagramPost: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var scheduledAt: Date
    public var caption: String
    public var username: String
    public var mediaType: String
    public var sourcePostID: UUID?
    public var sourcePhotoIDs: [UUID]
    public var stagedFiles: [ScheduledStagedFile]
    public var status: ScheduledPostStatus
    public var createdAt: Date
    public var updatedAt: Date
    public var publishedMediaID: String?
    public var permalink: String?
    public var remoteImageURL: String?
    public var publishedAt: Date?
    public var lastError: String?

    public init(
        id: String = UUID().uuidString,
        scheduledAt: Date,
        caption: String,
        username: String,
        mediaType: String,
        sourcePostID: UUID? = nil,
        sourcePhotoIDs: [UUID] = [],
        stagedFiles: [ScheduledStagedFile] = [],
        status: ScheduledPostStatus = .scheduled,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        publishedMediaID: String? = nil,
        permalink: String? = nil,
        remoteImageURL: String? = nil,
        publishedAt: Date? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.scheduledAt = scheduledAt
        self.caption = caption
        self.username = username
        self.mediaType = mediaType
        self.sourcePostID = sourcePostID
        self.sourcePhotoIDs = sourcePhotoIDs
        self.stagedFiles = stagedFiles
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.publishedMediaID = publishedMediaID
        self.permalink = permalink
        self.remoteImageURL = remoteImageURL
        self.publishedAt = publishedAt
        self.lastError = lastError
    }

    public var isCarousel: Bool {
        mediaType.uppercased() == "CAROUSEL_ALBUM"
    }

    public var formatLabel: String {
        isCarousel ? "Carousel" : "Feed"
    }

    public var isActiveQueueItem: Bool {
        status == .scheduled || status == .publishing || status == .failed
    }
}

public enum SchedulerStage: Equatable, Sendable {
    case preparing
    case uploading(index: Int, total: Int)
    case scheduling
    case scheduled(Date)

    public var displayMessage: String {
        switch self {
        case .preparing:
            return "Preparing export…"
        case .uploading(let index, let total):
            return total <= 1 ? "Uploading photo…" : "Uploading photo \(index) of \(total)…"
        case .scheduling:
            return "Scheduling post…"
        case .scheduled(let date):
            return "Scheduled for \(date.formatted(date: .abbreviated, time: .shortened))"
        }
    }
}

public enum SchedulerError: Error, LocalizedError, Equatable, Sendable {
    case invalidConfiguration(String)
    case serverError(String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let detail):
            return detail
        case .serverError(let detail):
            return "Scheduler: \(detail)"
        case .invalidResponse(let detail):
            return detail
        }
    }
}

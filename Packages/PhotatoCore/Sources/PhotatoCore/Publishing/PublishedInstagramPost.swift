import Foundation

/// Cached performance snapshot for an Instagram Feed post or Carousel.
public struct InstagramPostInsights: Codable, Equatable, Hashable, Sendable {
    public var views: Int
    public var reach: Int
    public var likes: Int
    public var comments: Int
    public var saved: Int
    public var shares: Int
    public var totalInteractions: Int
    public var fetchedAt: Date

    public init(
        views: Int = 0,
        reach: Int = 0,
        likes: Int = 0,
        comments: Int = 0,
        saved: Int = 0,
        shares: Int = 0,
        totalInteractions: Int = 0,
        fetchedAt: Date = Date()
    ) {
        self.views = views
        self.reach = reach
        self.likes = likes
        self.comments = comments
        self.saved = saved
        self.shares = shares
        self.totalInteractions = totalInteractions
        self.fetchedAt = fetchedAt
    }

    public var engagementRate: Double? {
        guard reach > 0 else { return nil }
        let interactions = totalInteractions > 0 ? totalInteractions : (likes + comments + saved + shares)
        return Double(interactions) / Double(reach)
    }
}

/// Persisted record of a live Instagram post (published from Photato or synced from `@username`).
/// Stored one file per media ID in `published/<mediaID>.json` so iCloud Drive syncs without conflicts.
public struct PublishedInstagramPost: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public var username: String
    public var caption: String
    public var mediaType: String
    public var permalink: String?
    public var remoteImageURL: String?
    public var publishedAt: Date
    public var publishedFromPhotato: Bool
    public var sourcePostID: UUID?
    public var sourcePhotoIDs: [UUID]
    public var insights: InstagramPostInsights?

    public init(
        id: String,
        username: String,
        caption: String,
        mediaType: String,
        permalink: String? = nil,
        remoteImageURL: String? = nil,
        publishedAt: Date = Date(),
        publishedFromPhotato: Bool = true,
        sourcePostID: UUID? = nil,
        sourcePhotoIDs: [UUID] = [],
        insights: InstagramPostInsights? = nil
    ) {
        self.id = id
        self.username = username
        self.caption = caption
        self.mediaType = mediaType
        self.permalink = permalink
        self.remoteImageURL = remoteImageURL
        self.publishedAt = publishedAt
        self.publishedFromPhotato = publishedFromPhotato
        self.sourcePostID = sourcePostID
        self.sourcePhotoIDs = sourcePhotoIDs
        self.insights = insights
    }

    public var isCarousel: Bool {
        mediaType.uppercased() == "CAROUSEL_ALBUM"
    }

    public var formatLabel: String {
        switch mediaType.uppercased() {
        case "CAROUSEL_ALBUM": return "Carousel"
        case "VIDEO", "REEL": return "Reel"
        default: return "Feed"
        }
    }
}

/// A single Instagram comment (with optional nested replies).
public struct InstagramComment: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let username: String
    public let text: String
    public let timestamp: Date
    public let likeCount: Int
    public let replies: [InstagramComment]

    public init(
        id: String,
        username: String,
        text: String,
        timestamp: Date,
        likeCount: Int = 0,
        replies: [InstagramComment] = []
    ) {
        self.id = id
        self.username = username
        self.text = text
        self.timestamp = timestamp
        self.likeCount = likeCount
        self.replies = replies
    }
}

/// Lightweight DTO returned when querying live media from Instagram Graph API.
public struct InstagramRemoteMedia: Equatable, Sendable {
    public let id: String
    public let caption: String
    public let mediaType: String
    public let mediaURL: String?
    public let permalink: String?
    public let timestamp: Date
    public let likeCount: Int?
    public let commentsCount: Int?

    public init(
        id: String,
        caption: String,
        mediaType: String,
        mediaURL: String?,
        permalink: String?,
        timestamp: Date,
        likeCount: Int?,
        commentsCount: Int?
    ) {
        self.id = id
        self.caption = caption
        self.mediaType = mediaType
        self.mediaURL = mediaURL
        self.permalink = permalink
        self.timestamp = timestamp
        self.likeCount = likeCount
        self.commentsCount = commentsCount
    }
}

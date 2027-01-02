import Foundation

/// Minimal mockable HTTP transport so Backblaze B2 & Instagram Graph API flows are 100% unit-testable.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw InstagramPublishError.invalidResponse("Unexpected non-HTTP response.")
        }
        return (data, http)
    }
}

public struct InstagramCredentials: Codable, Equatable, Sendable {
    public var accessToken: String
    public var userID: String
    public var username: String
    public var refreshedAt: Date

    public init(accessToken: String, userID: String, username: String, refreshedAt: Date = Date()) {
        self.accessToken = accessToken
        self.userID = userID
        self.username = username
        self.refreshedAt = refreshedAt
    }

    /// True when the 60-day long-lived token is older than 25 days and should be silently refreshed.
    public var needsRefresh: Bool {
        Date().timeIntervalSince(refreshedAt) > 25 * 24 * 60 * 60
    }
}

public struct BackblazeB2Credentials: Codable, Equatable, Sendable {
    public var keyID: String
    public var applicationKey: String
    public var bucketID: String
    public var bucketName: String

    public init(keyID: String, applicationKey: String, bucketID: String, bucketName: String) {
        self.keyID = keyID
        self.applicationKey = applicationKey
        self.bucketID = bucketID
        self.bucketName = bucketName
    }
}

public enum InstagramPublishStage: Equatable, Sendable {
    case preparing
    case uploading(index: Int, total: Int)
    case creatingPost
    case waitingForInstagram
    case publishing
    case cleaningUp
    case published(mediaID: String)

    public var displayMessage: String {
        switch self {
        case .preparing:
            return "Preparing export…"
        case .uploading(let index, let total):
            return total <= 1 ? "Uploading photo…" : "Uploading photo \(index) of \(total)…"
        case .creatingPost:
            return "Creating Instagram post…"
        case .waitingForInstagram:
            return "Waiting for Instagram…"
        case .publishing:
            return "Publishing to feed…"
        case .cleaningUp:
            return "Cleaning up…"
        case .published:
            return "Posted to Instagram!"
        }
    }
}

public enum InstagramPublishError: Error, LocalizedError, Equatable, Sendable {
    case noPhotos
    case tooManyPhotos(Int)
    case invalidCredentials(String)
    case b2Error(String)
    case instagramAPIError(String)
    case containerFailed(String)
    case timeout
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .noPhotos:
            return "There are no photos to publish."
        case .tooManyPhotos(let count):
            return "Instagram carousels support up to 20 photos (you have \(count))."
        case .invalidCredentials(let detail):
            return detail
        case .b2Error(let detail):
            return "Backblaze B2: \(detail)"
        case .instagramAPIError(let detail):
            return "Instagram: \(detail)"
        case .containerFailed(let detail):
            return "Instagram couldn't process this photo: \(detail)"
        case .timeout:
            return "Instagram took too long to process the upload. Please try again."
        case .invalidResponse(let detail):
            return detail
        }
    }
}

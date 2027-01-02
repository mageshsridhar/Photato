import Foundation

public struct InstagramProfile: Equatable, Sendable {
    public let userID: String
    public let username: String
}

public struct InstagramTokenRefreshResult: Equatable, Sendable {
    public let accessToken: String
    public let expiresIn: Int
}

/// Official Meta Instagram API with Instagram Login (`graph.instagram.com`) publisher.
/// Publishes single 3:4 feed photos and 2–20 slide carousels using temporary Backblaze B2 staging with guaranteed cleanup.
public struct InstagramPublisher: Sendable {
    private static let apiBase = "https://graph.instagram.com/v22.0"

    private let transport: any HTTPTransport
    private let b2Client: BackblazeB2Client
    private let pollIntervalNanoseconds: UInt64
    private let maxPollAttempts: Int

    public init(
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        pollIntervalNanoseconds: UInt64 = 1_500_000_000,
        maxPollAttempts: Int = 30
    ) {
        self.transport = transport
        self.b2Client = BackblazeB2Client(transport: transport)
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.maxPollAttempts = maxPollAttempts
    }

    public func fetchProfile(accessToken: String) async throws -> InstagramProfile {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw InstagramPublishError.invalidCredentials("Enter your Instagram Access Token.")
        }

        var components = URLComponents(string: "\(Self.apiBase)/me")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "user_id,username"),
            URLQueryItem(name: "access_token", value: token)
        ]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGProfileResponse.self, from: data)
        guard let resolvedID = decoded.user_id ?? decoded.id, !resolvedID.isEmpty else {
            throw InstagramPublishError.invalidResponse("Instagram did not return a user ID.")
        }
        return InstagramProfile(userID: resolvedID, username: decoded.username ?? "instagram")
    }

    public func refreshLongLivedToken(_ accessToken: String) async throws -> InstagramTokenRefreshResult {
        var components = URLComponents(string: "https://graph.instagram.com/refresh_access_token")!
        components.queryItems = [
            URLQueryItem(name: "grant_type", value: "ig_refresh_token"),
            URLQueryItem(name: "access_token", value: accessToken)
        ]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGTokenRefreshResponse.self, from: data)
        return InstagramTokenRefreshResult(
            accessToken: decoded.access_token,
            expiresIn: decoded.expires_in ?? 5_184_000
        )
    }

    /// Publishes 1 photo (Feed post) or 2–20 photos (Carousel) to Instagram, deleting all temporary B2 files afterward.
    public func publish(
        jpegs: [Data],
        caption: String,
        instagram: InstagramCredentials,
        b2: BackblazeB2Credentials,
        onProgress: @Sendable (InstagramPublishStage) -> Void
    ) async throws -> String {
        guard !jpegs.isEmpty else {
            throw InstagramPublishError.noPhotos
        }
        guard jpegs.count <= 20 else {
            throw InstagramPublishError.tooManyPhotos(jpegs.count)
        }

        onProgress(.preparing)
        let session = try await b2Client.authorize(
            keyID: b2.keyID,
            applicationKey: b2.applicationKey,
            bucketNameOverride: b2.bucketName
        )

        var uploadedFiles: [B2UploadedFile] = []
        let batchPrefix = "photato-stage/\(UUID().uuidString.prefix(8))"

        func cleanupStagedFiles() async {
            guard !uploadedFiles.isEmpty else { return }
            onProgress(.cleaningUp)
            for file in uploadedFiles {
                await b2Client.deleteFile(file, session: session)
            }
            uploadedFiles.removeAll()
        }

        do {
            for (idx, jpeg) in jpegs.enumerated() {
                onProgress(.uploading(index: idx + 1, total: jpegs.count))
                let fileName = String(format: "%@-%02d.jpg", batchPrefix, idx + 1)
                let uploaded = try await b2Client.uploadJPEG(jpeg, fileName: fileName, session: session)
                uploadedFiles.append(uploaded)
            }

            onProgress(.creatingPost)
            let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
            let containerID: String

            if uploadedFiles.count == 1, let only = uploadedFiles.first {
                containerID = try await createMediaContainer(
                    userID: instagram.userID,
                    accessToken: instagram.accessToken,
                    parameters: [
                        "image_url": only.publicURL.absoluteString,
                        "caption": trimmedCaption.isEmpty ? nil : trimmedCaption
                    ]
                )
            } else {
                var childIDs: [String] = []
                for file in uploadedFiles {
                    let childID = try await createMediaContainer(
                        userID: instagram.userID,
                        accessToken: instagram.accessToken,
                        parameters: [
                            "image_url": file.publicURL.absoluteString,
                            "is_carousel_item": "true"
                        ]
                    )
                    try await waitUntilContainerReady(containerID: childID, accessToken: instagram.accessToken)
                    childIDs.append(childID)
                }

                containerID = try await createMediaContainer(
                    userID: instagram.userID,
                    accessToken: instagram.accessToken,
                    parameters: [
                        "media_type": "CAROUSEL",
                        "children": childIDs.joined(separator: ","),
                        "caption": trimmedCaption.isEmpty ? nil : trimmedCaption
                    ]
                )
            }

            onProgress(.waitingForInstagram)
            try await waitUntilContainerReady(containerID: containerID, accessToken: instagram.accessToken)

            onProgress(.publishing)
            let publishedID = try await publishContainer(
                userID: instagram.userID,
                containerID: containerID,
                accessToken: instagram.accessToken
            )

            await cleanupStagedFiles()
            onProgress(.published(mediaID: publishedID))
            return publishedID
        } catch {
            await cleanupStagedFiles()
            throw error
        }
    }

    // MARK: - Graph API Helpers

    private func createMediaContainer(
        userID: String,
        accessToken: String,
        parameters: [String: String?]
    ) async throws -> String {
        guard let url = URL(string: "\(Self.apiBase)/\(userID)/media") else {
            throw InstagramPublishError.invalidResponse("Invalid Instagram media endpoint.")
        }

        var formItems: [URLQueryItem] = [
            URLQueryItem(name: "access_token", value: accessToken)
        ]
        for (key, value) in parameters.sorted(by: { $0.key < $1.key }) {
            if let value {
                formItems.append(URLQueryItem(name: key, value: value))
            }
        }

        var components = URLComponents()
        components.queryItems = formItems

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data((components.percentEncodedQuery ?? "").utf8)

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGIDResponse.self, from: data)
        return decoded.id
    }

    private func waitUntilContainerReady(containerID: String, accessToken: String) async throws {
        var components = URLComponents(string: "\(Self.apiBase)/\(containerID)")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "status_code,status"),
            URLQueryItem(name: "access_token", value: accessToken)
        ]

        for attempt in 0..<maxPollAttempts {
            var req = URLRequest(url: components.url!)
            req.httpMethod = "GET"

            let (data, resp) = try await transport.send(req)
            guard (200..<300).contains(resp.statusCode) else {
                throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
            }

            let status = try JSONDecoder().decode(IGContainerStatusResponse.self, from: data)
            switch status.status_code {
            case "FINISHED", "PUBLISHED", nil:
                return
            case "ERROR", "EXPIRED":
                throw InstagramPublishError.containerFailed(status.status ?? status.status_code ?? "Unknown error")
            default:
                if attempt + 1 < maxPollAttempts {
                    try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
                }
            }
        }

        throw InstagramPublishError.timeout
    }

    private func publishContainer(
        userID: String,
        containerID: String,
        accessToken: String
    ) async throws -> String {
        guard let url = URL(string: "\(Self.apiBase)/\(userID)/media_publish") else {
            throw InstagramPublishError.invalidResponse("Invalid Instagram publish endpoint.")
        }

        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "creation_id", value: containerID),
            URLQueryItem(name: "access_token", value: accessToken)
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data((components.percentEncodedQuery ?? "").utf8)

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGIDResponse.self, from: data)
        return decoded.id
    }

    private func parseGraphError(from data: Data, status: Int) -> String {
        if let envelope = try? JSONDecoder().decode(IGErrorEnvelope.self, from: data),
           let msg = envelope.error?.message, !msg.isEmpty {
            return msg
        }
        return "HTTP \(status)"
    }
}

private struct IGProfileResponse: Decodable {
    let id: String?
    let user_id: String?
    let username: String?
}

private struct IGTokenRefreshResponse: Decodable {
    let access_token: String
    let expires_in: Int?
}

private struct IGIDResponse: Decodable {
    let id: String
}

private struct IGContainerStatusResponse: Decodable {
    let status_code: String?
    let status: String?
}

private struct IGErrorEnvelope: Decodable {
    struct Inner: Decodable {
        let message: String?
    }
    let error: Inner?
}

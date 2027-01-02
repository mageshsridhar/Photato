import Foundation

public struct InstagramProfile: Equatable, Sendable {
    public let userID: String
    public let username: String
    public let apiBackend: InstagramAPIBackend

    public init(userID: String, username: String, apiBackend: InstagramAPIBackend = .instagramGraph) {
        self.userID = userID
        self.username = username
        self.apiBackend = apiBackend
    }
}

public struct InstagramTokenRefreshResult: Equatable, Sendable {
    public let accessToken: String
    public let expiresIn: Int
}

/// Official Meta Instagram Graph API publisher supporting BOTH:
/// - Instagram Login tokens (`IGA...` / `IGAA...` -> `graph.instagram.com`)
/// - Facebook / Business Login tokens (`EAA...` -> `graph.facebook.com`)
///
/// Publishes single 3:4 feed photos and 2–20 slide carousels using temporary Backblaze B2 staging with guaranteed cleanup.
public struct InstagramPublisher: Sendable {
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

    public func fetchProfile(accessToken: String, accountIDOverride: String? = nil) async throws -> InstagramProfile {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw InstagramPublishError.invalidCredentials("Enter your Instagram Access Token.")
        }

        let trimmedID = accountIDOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let backend = InstagramAPIBackend.detect(forToken: token)

        switch backend {
        case .instagramGraph:
            return try await fetchInstagramGraphProfile(token: token)
        case .facebookGraph:
            return try await fetchFacebookGraphProfile(token: token, accountIDOverride: trimmedID)
        }
    }

    private func fetchInstagramGraphProfile(token: String) async throws -> InstagramProfile {
        var components = URLComponents(string: "\(InstagramAPIBackend.instagramGraph.baseURL)/me")!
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
        return InstagramProfile(
            userID: resolvedID,
            username: decoded.username ?? "instagram",
            apiBackend: .instagramGraph
        )
    }

    private func fetchFacebookGraphProfile(token: String, accountIDOverride: String?) async throws -> InstagramProfile {
        let base = InstagramAPIBackend.facebookGraph.baseURL

        // 1. If the user provided their Instagram Account ID (shown right under their handle in Meta Dashboard), verify it directly
        if let accountIDOverride, !accountIDOverride.isEmpty {
            var components = URLComponents(string: "\(base)/\(accountIDOverride)")!
            components.queryItems = [
                URLQueryItem(name: "fields", value: "id,username,name"),
                URLQueryItem(name: "access_token", value: token)
            ]
            var req = URLRequest(url: components.url!)
            req.httpMethod = "GET"

            let (data, resp) = try await transport.send(req)
            guard (200..<300).contains(resp.statusCode) else {
                throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
            }
            let decoded = try JSONDecoder().decode(IGProfileResponse.self, from: data)
            let resolvedID = decoded.id ?? accountIDOverride
            let handle = decoded.username ?? decoded.name ?? "instagram"
            return InstagramProfile(userID: resolvedID, username: handle, apiBackend: .facebookGraph)
        }

        // 2. Auto-discover via linked Facebook Pages (/me/accounts?fields=instagram_business_account{id,username})
        var accountsComponents = URLComponents(string: "\(base)/me/accounts")!
        accountsComponents.queryItems = [
            URLQueryItem(name: "fields", value: "instagram_business_account{id,username}"),
            URLQueryItem(name: "access_token", value: token)
        ]
        var accountsReq = URLRequest(url: accountsComponents.url!)
        accountsReq.httpMethod = "GET"

        let (accountsData, accountsResp) = try await transport.send(accountsReq)
        if (200..<300).contains(accountsResp.statusCode),
           let pages = try? JSONDecoder().decode(FBPagesResponse.self, from: accountsData),
           let igAccount = pages.data.compactMap(\.instagram_business_account).first {
            return InstagramProfile(
                userID: igAccount.id,
                username: igAccount.username ?? "instagram",
                apiBackend: .facebookGraph
            )
        }

        // 3. Fallback: verify token validity via Facebook /me (note: Facebook User node does not support `username`)
        var meComponents = URLComponents(string: "\(base)/me")!
        meComponents.queryItems = [
            URLQueryItem(name: "fields", value: "id,name"),
            URLQueryItem(name: "access_token", value: token)
        ]
        var meReq = URLRequest(url: meComponents.url!)
        meReq.httpMethod = "GET"

        let (meData, meResp) = try await transport.send(meReq)
        guard (200..<300).contains(meResp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: meData, status: meResp.statusCode))
        }

        throw InstagramPublishError.invalidCredentials(
            "Token is valid! Now paste your numeric Instagram Account ID (shown right under your username in Meta Dashboard) into Account ID above."
        )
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

        let apiBase = instagram.apiBackend.baseURL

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
                var params: [String: Any] = [
                    "image_url": only.publicURL.absoluteString
                ]
                if !trimmedCaption.isEmpty {
                    params["caption"] = trimmedCaption
                }
                containerID = try await createMediaContainer(
                    apiBase: apiBase,
                    userID: instagram.userID,
                    accessToken: instagram.accessToken,
                    parameters: params
                )
            } else {
                var childIDs: [String] = []
                for file in uploadedFiles {
                    let childID = try await createMediaContainer(
                        apiBase: apiBase,
                        userID: instagram.userID,
                        accessToken: instagram.accessToken,
                        parameters: [
                            "image_url": file.publicURL.absoluteString,
                            "is_carousel_item": true
                        ]
                    )
                    try await waitUntilContainerReady(
                        apiBase: apiBase,
                        containerID: childID,
                        accessToken: instagram.accessToken
                    )
                    childIDs.append(childID)
                }

                var parentParams: [String: Any] = [
                    "media_type": "CAROUSEL",
                    "children": childIDs.joined(separator: ",")
                ]
                if !trimmedCaption.isEmpty {
                    parentParams["caption"] = trimmedCaption
                }
                containerID = try await createMediaContainer(
                    apiBase: apiBase,
                    userID: instagram.userID,
                    accessToken: instagram.accessToken,
                    parameters: parentParams
                )
            }

            onProgress(.waitingForInstagram)
            try await waitUntilContainerReady(
                apiBase: apiBase,
                containerID: containerID,
                accessToken: instagram.accessToken
            )

            onProgress(.publishing)
            let publishedID = try await publishContainer(
                apiBase: apiBase,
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

    // MARK: - Insights & Published Media Fetching

    public func fetchMediaDetails(mediaID: String, credentials: InstagramCredentials) async throws -> InstagramRemoteMedia {
        let apiBase = credentials.apiBackend.baseURL
        var components = URLComponents(string: "\(apiBase)/\(mediaID)")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "id,caption,media_type,media_url,thumbnail_url,permalink,timestamp,like_count,comments_count"),
            URLQueryItem(name: "access_token", value: credentials.accessToken)
        ]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let item = try JSONDecoder().decode(IGMediaItemResponse.self, from: data)
        return item.toRemoteMedia()
    }

    public func fetchRecentMedia(limit: Int = 25, credentials: InstagramCredentials) async throws -> [InstagramRemoteMedia] {
        let apiBase = credentials.apiBackend.baseURL
        var components = URLComponents(string: "\(apiBase)/\(credentials.userID)/media")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "id,caption,media_type,media_url,thumbnail_url,permalink,timestamp,like_count,comments_count"),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 50))),
            URLQueryItem(name: "access_token", value: credentials.accessToken)
        ]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let list = try JSONDecoder().decode(IGMediaListResponse.self, from: data)
        return list.data.map { $0.toRemoteMedia() }
    }

    public func fetchMediaInsights(
        mediaID: String,
        fallbackLikes: Int? = nil,
        fallbackComments: Int? = nil,
        credentials: InstagramCredentials
    ) async throws -> InstagramPostInsights {
        let fullMetrics = "views,reach,likes,comments,saved,shares,total_interactions"
        let coreMetrics = "views,reach,saved,shares,total_interactions"

        let metricMap: [String: Int]
        do {
            metricMap = try await requestInsightsMetrics(mediaID: mediaID, metrics: fullMetrics, credentials: credentials)
        } catch {
            metricMap = try await requestInsightsMetrics(mediaID: mediaID, metrics: coreMetrics, credentials: credentials)
        }

        let likes = metricMap["likes"] ?? fallbackLikes ?? 0
        let comments = metricMap["comments"] ?? fallbackComments ?? 0
        let saved = metricMap["saved"] ?? 0
        let shares = metricMap["shares"] ?? 0
        let views = metricMap["views"] ?? 0
        let reach = metricMap["reach"] ?? 0
        let interactions = metricMap["total_interactions"] ?? (likes + comments + saved + shares)

        return InstagramPostInsights(
            views: views,
            reach: reach,
            likes: likes,
            comments: comments,
            saved: saved,
            shares: shares,
            totalInteractions: interactions,
            fetchedAt: Date()
        )
    }

    public func fetchMediaComments(
        mediaID: String,
        limit: Int = 50,
        credentials: InstagramCredentials
    ) async throws -> [InstagramComment] {
        let apiBase = credentials.apiBackend.baseURL
        var components = URLComponents(string: "\(apiBase)/\(mediaID)/comments")!
        components.queryItems = [
            URLQueryItem(name: "fields", value: "id,text,username,timestamp,like_count,replies{id,text,username,timestamp,like_count}"),
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 50))),
            URLQueryItem(name: "access_token", value: credentials.accessToken)
        ]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGCommentsListResponse.self, from: data)
        return decoded.data.map { $0.toComment() }
    }

    private func requestInsightsMetrics(
        mediaID: String,
        metrics: String,
        credentials: InstagramCredentials
    ) async throws -> [String: Int] {
        let apiBase = credentials.apiBackend.baseURL
        var components = URLComponents(string: "\(apiBase)/\(mediaID)/insights")!
        components.queryItems = [
            URLQueryItem(name: "metric", value: metrics),
            URLQueryItem(name: "access_token", value: credentials.accessToken)
        ]

        var req = URLRequest(url: components.url!)
        req.httpMethod = "GET"

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGInsightsResponse.self, from: data)
        var map: [String: Int] = [:]
        for entry in decoded.data {
            if let value = entry.values.first?.value {
                map[entry.name] = value
            }
        }
        return map
    }

    // MARK: - Graph API Helpers

    private func createMediaContainer(
        apiBase: String,
        userID: String,
        accessToken: String,
        parameters: [String: Any]
    ) async throws -> String {
        guard let url = URL(string: "\(apiBase)/\(userID)/media") else {
            throw InstagramPublishError.invalidResponse("Invalid Instagram media endpoint.")
        }

        var payload = parameters
        payload["access_token"] = accessToken

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.instagramAPIError(parseGraphError(from: data, status: resp.statusCode))
        }

        let decoded = try JSONDecoder().decode(IGIDResponse.self, from: data)
        return decoded.id
    }

    private func waitUntilContainerReady(apiBase: String, containerID: String, accessToken: String) async throws {
        var components = URLComponents(string: "\(apiBase)/\(containerID)")!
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
        apiBase: String,
        userID: String,
        containerID: String,
        accessToken: String
    ) async throws -> String {
        guard let url = URL(string: "\(apiBase)/\(userID)/media_publish") else {
            throw InstagramPublishError.invalidResponse("Invalid Instagram publish endpoint.")
        }

        let payload: [String: Any] = [
            "creation_id": containerID,
            "access_token": accessToken
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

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
    let name: String?
}

private struct FBPagesResponse: Decodable {
    struct IGAccount: Decodable {
        let id: String
        let username: String?
    }
    struct Page: Decodable {
        let instagram_business_account: IGAccount?
    }
    let data: [Page]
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

private struct IGMediaListResponse: Decodable {
    let data: [IGMediaItemResponse]
}

private struct IGMediaItemResponse: Decodable {
    let id: String
    let caption: String?
    let media_type: String?
    let media_url: String?
    let thumbnail_url: String?
    let permalink: String?
    let timestamp: String?
    let like_count: Int?
    let comments_count: Int?

    func toRemoteMedia() -> InstagramRemoteMedia {
        InstagramRemoteMedia(
            id: id,
            caption: caption ?? "",
            mediaType: media_type ?? "IMAGE",
            mediaURL: thumbnail_url ?? media_url,
            permalink: permalink,
            timestamp: Self.parseInstagramTimestamp(timestamp) ?? Date(),
            likeCount: like_count,
            commentsCount: comments_count
        )
    }

    static func parseInstagramTimestamp(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let d = standard.date(from: raw) { return d }

        // Meta Graph API often formats offsets without a colon: "2027-01-01T18:30:00+0000"
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return df.date(from: raw)
    }
}

private struct IGInsightsResponse: Decodable {
    struct MetricValue: Decodable {
        let value: Int?
    }
    struct MetricEntry: Decodable {
        let name: String
        let values: [MetricValue]
    }
    let data: [MetricEntry]
}

private struct IGCommentsListResponse: Decodable {
    let data: [IGCommentItemResponse]
}

private struct IGCommentItemResponse: Decodable {
    struct RepliesEnvelope: Decodable {
        let data: [IGCommentItemResponse]
    }

    let id: String
    let text: String?
    let username: String?
    let timestamp: String?
    let like_count: Int?
    let replies: RepliesEnvelope?

    func toComment() -> InstagramComment {
        InstagramComment(
            id: id,
            username: username ?? "instagram",
            text: text ?? "",
            timestamp: IGMediaItemResponse.parseInstagramTimestamp(timestamp) ?? Date(),
            likeCount: like_count ?? 0,
            replies: (replies?.data ?? []).map { $0.toComment() }
        )
    }
}

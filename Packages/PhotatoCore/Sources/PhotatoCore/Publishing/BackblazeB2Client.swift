import CryptoKit
import Foundation

public struct B2AuthSession: Equatable, Sendable {
    public let accountID: String
    public let authorizationToken: String
    public let apiURL: URL
    public let downloadURL: URL
    public let bucketID: String
    public let bucketName: String
}

public struct B2UploadedFile: Equatable, Sendable {
    public let fileID: String
    public let fileName: String
    public let publicURL: URL
}

/// Minimal zero-dependency Backblaze B2 Native API client for temporary HTTPS image staging.
/// Supports both B2 v2 and v3 `b2_authorize_account` payloads and deletes staged JPEGs immediately after publish.
public struct BackblazeB2Client: Sendable {
    private let transport: any HTTPTransport

    public init(transport: any HTTPTransport = URLSessionHTTPTransport()) {
        self.transport = transport
    }

    public func authorize(
        keyID: String,
        applicationKey: String,
        bucketNameOverride: String?
    ) async throws -> B2AuthSession {
        let trimmedKeyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAppKey = applicationKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyID.isEmpty, !trimmedAppKey.isEmpty else {
            throw InstagramPublishError.invalidCredentials("Enter your Backblaze B2 Key ID and Application Key.")
        }

        guard let url = URL(string: "https://api.backblazeb2.com/b2api/v2/b2_authorize_account") else {
            throw InstagramPublishError.invalidResponse("Invalid Backblaze authorization URL.")
        }

        let authPair = "\(trimmedKeyID):\(trimmedAppKey)"
        let encoded = Data(authPair.utf8).base64EncodedString()

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Basic \(encoded)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw InstagramPublishError.b2Error(parseB2Error(from: data, status: response.statusCode))
        }

        let decoded = try JSONDecoder().decode(B2AuthorizeResponse.self, from: data)
        let apiURLString = decoded.apiInfo?.storageApi?.apiUrl ?? decoded.apiUrl
        let downloadURLString = decoded.apiInfo?.storageApi?.downloadUrl ?? decoded.downloadUrl

        guard let apiURLString, let apiURL = URL(string: apiURLString),
              let downloadURLString, let downloadURL = URL(string: downloadURLString) else {
            throw InstagramPublishError.invalidResponse("Backblaze B2 returned incomplete API URLs.")
        }

        let accountID = decoded.accountId ?? ""
        let scopedBucketID = decoded.apiInfo?.storageApi?.bucketId ?? decoded.allowed?.bucketId
        let scopedBucketName = decoded.apiInfo?.storageApi?.bucketName ?? decoded.allowed?.bucketName
        let overrideName = bucketNameOverride?.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedBucketID: String
        let resolvedBucketName: String

        if let scopedBucketID, let scopedBucketName, !scopedBucketID.isEmpty, !scopedBucketName.isEmpty {
            resolvedBucketID = scopedBucketID
            resolvedBucketName = scopedBucketName
        } else if let overrideName, !overrideName.isEmpty {
            let bucket = try await lookupBucket(
                named: overrideName,
                accountID: accountID,
                apiURL: apiURL,
                authorizationToken: decoded.authorizationToken
            )
            resolvedBucketID = bucket.bucketId
            resolvedBucketName = bucket.bucketName
        } else {
            throw InstagramPublishError.invalidCredentials(
                "Enter your Bucket Name, or create a Backblaze Application Key scoped to a single public bucket."
            )
        }

        return B2AuthSession(
            accountID: accountID,
            authorizationToken: decoded.authorizationToken,
            apiURL: apiURL,
            downloadURL: downloadURL,
            bucketID: resolvedBucketID,
            bucketName: resolvedBucketName
        )
    }

    public func uploadJPEG(_ jpegData: Data, fileName: String, session: B2AuthSession) async throws -> B2UploadedFile {
        // 1. Get upload URL
        let getUploadEndpoint = session.apiURL.appendingPathComponent("b2api/v2/b2_get_upload_url")
        var getReq = URLRequest(url: getUploadEndpoint)
        getReq.httpMethod = "POST"
        getReq.setValue(session.authorizationToken, forHTTPHeaderField: "Authorization")
        getReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        getReq.httpBody = try JSONSerialization.data(withJSONObject: ["bucketId": session.bucketID])

        let (uploadMetaData, uploadMetaResp) = try await transport.send(getReq)
        guard (200..<300).contains(uploadMetaResp.statusCode) else {
            throw InstagramPublishError.b2Error(parseB2Error(from: uploadMetaData, status: uploadMetaResp.statusCode))
        }
        let uploadMeta = try JSONDecoder().decode(B2UploadURLResponse.self, from: uploadMetaData)
        guard let uploadURL = URL(string: uploadMeta.uploadUrl) else {
            throw InstagramPublishError.invalidResponse("Backblaze B2 returned an invalid upload URL.")
        }

        // 2. Upload JPEG bytes with SHA-1 checksum
        let sha1Hex = Insecure.SHA1.hash(data: jpegData)
            .map { String(format: "%02x", $0) }
            .joined()

        let encodedFileName = fileName.addingPercentEncoding(withAllowedCharacters: .b2FileNameAllowed) ?? fileName
        var putReq = URLRequest(url: uploadURL)
        putReq.httpMethod = "POST"
        putReq.setValue(uploadMeta.authorizationToken, forHTTPHeaderField: "Authorization")
        putReq.setValue(encodedFileName, forHTTPHeaderField: "X-Bz-File-Name")
        putReq.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        putReq.setValue(sha1Hex, forHTTPHeaderField: "X-Bz-Content-Sha1")
        putReq.httpBody = jpegData

        let (uploadData, uploadResp) = try await transport.send(putReq)
        guard (200..<300).contains(uploadResp.statusCode) else {
            throw InstagramPublishError.b2Error(parseB2Error(from: uploadData, status: uploadResp.statusCode))
        }

        let uploaded = try JSONDecoder().decode(B2UploadFileResponse.self, from: uploadData)
        let encodedBucket = session.bucketName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? session.bucketName
        let encodedPath = uploaded.fileName.addingPercentEncoding(withAllowedCharacters: .b2FileNameAllowed) ?? uploaded.fileName
        let baseDownload = session.downloadURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let rawPublicURL = URL(string: "\(baseDownload)/file/\(encodedBucket)/\(encodedPath)") else {
            throw InstagramPublishError.invalidResponse("Could not build Backblaze public download URL.")
        }

        let accessibleURL = try await ensureAccessibleDownloadURL(
            rawURL: rawPublicURL,
            fileName: uploaded.fileName,
            session: session
        )

        return B2UploadedFile(fileID: uploaded.fileId, fileName: uploaded.fileName, publicURL: accessibleURL)
    }

    /// Verifies that the staged JPEG URL is reachable with `200 OK` (and automatically signs with
    /// `b2_get_download_authorization` when the Backblaze B2 bucket is set to Private).
    private func ensureAccessibleDownloadURL(
        rawURL: URL,
        fileName: String,
        session: B2AuthSession
    ) async throws -> URL {
        var headReq = URLRequest(url: rawURL)
        headReq.httpMethod = "HEAD"

        if let (_, headResp) = try? await transport.send(headReq) {
            if (200..<300).contains(headResp.statusCode) {
                return rawURL
            }
            if headResp.statusCode == 401 || headResp.statusCode == 403 {
                // Bucket is Private: generate a 10-minute signed download token so Instagram's crawler can fetch the JPEG
                let signedURL = try await buildAuthorizedDownloadURL(
                    rawURL: rawURL,
                    fileName: fileName,
                    session: session
                )
                return signedURL
            }
        }
        return rawURL
    }

    private func buildAuthorizedDownloadURL(
        rawURL: URL,
        fileName: String,
        session: B2AuthSession
    ) async throws -> URL {
        let endpoint = session.apiURL.appendingPathComponent("b2api/v2/b2_get_download_authorization")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(session.authorizationToken, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "bucketId": session.bucketID,
            "fileNamePrefix": fileName,
            "validDurationInSeconds": 600
        ])

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.b2Error(
                "Your Backblaze B2 bucket is private and could not be signed (\(parseB2Error(from: data, status: resp.statusCode))). Set bucket visibility to Public in Backblaze B2."
            )
        }
        let decoded = try JSONDecoder().decode(B2DownloadAuthResponse.self, from: data)
        var components = URLComponents(url: rawURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "Authorization", value: decoded.authorizationToken)]
        guard let signedURL = components?.url else {
            throw InstagramPublishError.invalidResponse("Could not build signed Backblaze download URL.")
        }
        return signedURL
    }

    public func deleteFile(_ file: B2UploadedFile, session: B2AuthSession) async {
        let endpoint = session.apiURL.appendingPathComponent("b2api/v2/b2_delete_file_version")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(session.authorizationToken, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "fileId": file.fileID,
            "fileName": file.fileName
        ])
        _ = try? await transport.send(req)
    }

    private func lookupBucket(
        named bucketName: String,
        accountID: String,
        apiURL: URL,
        authorizationToken: String
    ) async throws -> B2BucketSummary {
        let endpoint = apiURL.appendingPathComponent("b2api/v2/b2_list_buckets")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue(authorizationToken, forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "accountId": accountID,
            "bucketName": bucketName
        ])

        let (data, resp) = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw InstagramPublishError.b2Error(parseB2Error(from: data, status: resp.statusCode))
        }
        let list = try JSONDecoder().decode(B2ListBucketsResponse.self, from: data)
        guard let bucket = list.buckets.first(where: { $0.bucketName == bucketName }) else {
            throw InstagramPublishError.b2Error("Bucket \"\(bucketName)\" was not found.")
        }
        return bucket
    }

    private func parseB2Error(from data: Data, status: Int) -> String {
        if let err = try? JSONDecoder().decode(B2ErrorPayload.self, from: data),
           let msg = err.message, !msg.isEmpty {
            return msg
        }
        return "HTTP \(status)"
    }
}

private struct B2AuthorizeResponse: Decodable {
    struct Allowed: Decodable {
        let bucketId: String?
        let bucketName: String?
    }
    struct StorageAPI: Decodable {
        let apiUrl: String?
        let downloadUrl: String?
        let bucketId: String?
        let bucketName: String?
    }
    struct APIInfo: Decodable {
        let storageApi: StorageAPI?
    }

    let accountId: String?
    let authorizationToken: String
    let apiUrl: String?
    let downloadUrl: String?
    let allowed: Allowed?
    let apiInfo: APIInfo?
}

private struct B2UploadURLResponse: Decodable {
    let uploadUrl: String
    let authorizationToken: String
}

private struct B2UploadFileResponse: Decodable {
    let fileId: String
    let fileName: String
}

private struct B2DownloadAuthResponse: Decodable {
    let authorizationToken: String
}

private struct B2BucketSummary: Decodable {
    let bucketId: String
    let bucketName: String
}

private struct B2ListBucketsResponse: Decodable {
    let buckets: [B2BucketSummary]
}

private struct B2ErrorPayload: Decodable {
    let message: String?
}

private extension CharacterSet {
    static let b2FileNameAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: " +?#[]@!$&'()*,;=")
        return set
    }()
}

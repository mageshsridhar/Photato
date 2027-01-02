import Foundation
import Testing
@testable import PhotatoCore

private final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    private let handler: @Sendable (URLRequest) throws -> (Int, Data)

    init(handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let (status, data) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (data, response)
    }
}

@Suite("Backblaze B2 Staging & Instagram Publisher")
struct InstagramPublisherTests {
    private let sampleIG = InstagramCredentials(
        accessToken: "IG_LONG_TOKEN",
        userID: "17841400001",
        username: "framesbymagesh",
        refreshedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    private let sampleB2 = BackblazeB2Credentials(
        keyID: "004keyid",
        applicationKey: "K004secret",
        bucketID: "bucket-123",
        bucketName: "photato-stage"
    )

    @Test func `verifies Instagram profile and refreshes long-lived token`() async throws {
        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if url.contains("/me") {
                return (200, Data(#"{"user_id":"17841400001","username":"framesbymagesh"}"#.utf8))
            }
            if url.contains("refresh_access_token") {
                return (200, Data(#"{"access_token":"IG_REFRESHED_TOKEN","token_type":"bearer","expires_in":5184000}"#.utf8))
            }
            return (404, Data())
        }

        let publisher = InstagramPublisher(transport: transport, pollIntervalNanoseconds: 1_000)
        let profile = try await publisher.fetchProfile(accessToken: "IG_LONG_TOKEN")
        #expect(profile.userID == "17841400001")
        #expect(profile.username == "framesbymagesh")

        let refreshed = try await publisher.refreshLongLivedToken("IG_LONG_TOKEN")
        #expect(refreshed.accessToken == "IG_REFRESHED_TOKEN")
        #expect(refreshed.expiresIn == 5_184_000)
    }

    @Test func `authorizes Backblaze B2 v3 bucket-scoped key and builds public download URL`() async throws {
        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if url.contains("b2_authorize_account") {
                return (200, Data("""
                {
                  "accountId": "acct-1",
                  "authorizationToken": "auth-tok",
                  "apiInfo": {
                    "storageApi": {
                      "apiUrl": "https://api005.backblazeb2.com",
                      "downloadUrl": "https://f005.backblazeb2.com",
                      "bucketId": "bucket-123",
                      "bucketName": "photato-stage",
                      "capabilities": ["writeFiles", "deleteFiles", "readFiles"]
                    }
                  }
                }
                """.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data(#"{"bucketId":"bucket-123","uploadUrl":"https://pod.backblazeb2.com/upload","authorizationToken":"upload-tok"}"#.utf8))
            }
            if url.contains("/upload") {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "image/jpeg")
                #expect(request.value(forHTTPHeaderField: "X-Bz-Content-Sha1")?.count == 40)
                return (200, Data(#"{"fileId":"4_z123","fileName":"photato-stage/test.jpg"}"#.utf8))
            }
            return (404, Data())
        }

        let b2 = BackblazeB2Client(transport: transport)
        let session = try await b2.authorize(keyID: "004keyid", applicationKey: "K004secret", bucketNameOverride: nil)
        #expect(session.bucketID == "bucket-123")
        #expect(session.bucketName == "photato-stage")

        let uploaded = try await b2.uploadJPEG(Data("jpeg-bytes".utf8), fileName: "photato-stage/test.jpg", session: session)
        #expect(uploaded.fileID == "4_z123")
        #expect(uploaded.publicURL.absoluteString == "https://f005.backblazeb2.com/file/photato-stage/photato-stage/test.jpg")
    }

    @Test func `publishes single photo to Instagram and deletes staged B2 file afterward`() async throws {
        let deletedFileIDs = LockedBox<[String]>([])
        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if url.contains("b2_authorize_account") {
                return (200, Data(#"{"authorizationToken":"auth","apiUrl":"https://api.b2.test","downloadUrl":"https://f.b2.test","allowed":{"bucketId":"bucket-123","bucketName":"photato-stage"}}"#.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data(#"{"uploadUrl":"https://up.b2.test/put","authorizationToken":"up-tok"}"#.utf8))
            }
            if url.contains("up.b2.test/put") {
                let name = request.value(forHTTPHeaderField: "X-Bz-File-Name") ?? "img.jpg"
                return (200, Data("{\"fileId\":\"fid-1\",\"fileName\":\"\(name)\"}".utf8))
            }
            if url.contains("b2_delete_file_version") {
                if let body = request.httpBody,
                   let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let fid = json["fileId"] as? String {
                    deletedFileIDs.mutate { $0.append(fid) }
                }
                return (200, Data(#"{"fileId":"fid-1","fileName":"img.jpg"}"#.utf8))
            }
            if url.contains("graph.instagram.com") && url.contains("/media_publish") {
                return (200, Data(#"{"id":"ig-post-999"}"#.utf8))
            }
            if url.contains("graph.instagram.com") && url.contains("/media") && request.httpMethod == "POST" {
                let json = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
                #expect((json["image_url"] as? String)?.hasPrefix("https://f.b2.test/file/") == true)
                #expect(json["caption"] as? String == "Golden hour")
                return (200, Data(#"{"id":"container-1"}"#.utf8))
            }
            if url.contains("graph.instagram.com") && url.contains("container-1") {
                return (200, Data(#"{"status_code":"FINISHED"}"#.utf8))
            }
            return (404, Data())
        }

        let publisher = InstagramPublisher(transport: transport, pollIntervalNanoseconds: 1_000)
        let mediaID = try await publisher.publish(
            jpegs: [Data("photo-1".utf8)],
            caption: "Golden hour",
            instagram: sampleIG,
            b2: sampleB2
        ) { _ in }

        #expect(mediaID == "ig-post-999")
        #expect(deletedFileIDs.value == ["fid-1"])
    }

    @Test func `publishes 3-slide carousel in exact order and cleans up all staged B2 files`() async throws {
        let uploadCounter = LockedBox<Int>(0)
        let childCounter = LockedBox<Int>(0)
        let capturedParentBody = LockedBox<String>("")
        let deletedFileIDs = LockedBox<[String]>([])

        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if url.contains("b2_authorize_account") {
                return (200, Data(#"{"authorizationToken":"auth","apiUrl":"https://api.b2.test","downloadUrl":"https://f.b2.test","allowed":{"bucketId":"bucket-123","bucketName":"photato-stage"}}"#.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data(#"{"uploadUrl":"https://up.b2.test/put","authorizationToken":"up-tok"}"#.utf8))
            }
            if url.contains("up.b2.test/put") {
                let n = uploadCounter.mutate { $0 += 1; return $0 }
                let name = request.value(forHTTPHeaderField: "X-Bz-File-Name") ?? "img-\(n).jpg"
                return (200, Data("{\"fileId\":\"fid-\(n)\",\"fileName\":\"\(name)\"}".utf8))
            }
            if url.contains("b2_delete_file_version") {
                if let body = request.httpBody,
                   let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let fid = json["fileId"] as? String {
                    deletedFileIDs.mutate { $0.append(fid) }
                }
                return (200, Data(#"{}"#.utf8))
            }
            if url.contains("graph.instagram.com") && url.contains("/media_publish") {
                return (200, Data(#"{"id":"ig-carousel-777"}"#.utf8))
            }
            if url.contains("graph.instagram.com") && url.contains("/media") && request.httpMethod == "POST" {
                let json = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
                if json["is_carousel_item"] as? Bool == true {
                    let n = childCounter.mutate { $0 += 1; return $0 }
                    return (200, Data("{\"id\":\"child-\(n)\"}".utf8))
                } else {
                    let children = json["children"] as? String ?? ""
                    let mediaType = json["media_type"] as? String ?? ""
                    capturedParentBody.mutate { $0 = "\(mediaType):\(children)" }
                    return (200, Data(#"{"id":"carousel-parent-1"}"#.utf8))
                }
            }
            if url.contains("graph.instagram.com") && url.contains("fields=status_code") {
                return (200, Data(#"{"status_code":"FINISHED"}"#.utf8))
            }
            return (404, Data())
        }

        let publisher = InstagramPublisher(transport: transport, pollIntervalNanoseconds: 1_000)
        let mediaID = try await publisher.publish(
            jpegs: [Data("1".utf8), Data("2".utf8), Data("3".utf8)],
            caption: "Coastal dusk series",
            instagram: sampleIG,
            b2: sampleB2
        ) { _ in }

        #expect(mediaID == "ig-carousel-777")
        #expect(capturedParentBody.value == "CAROUSEL:child-1,child-2,child-3")
        #expect(deletedFileIDs.value == ["fid-1", "fid-2", "fid-3"])
    }

    @Test func `cleans up staged B2 files even when Instagram publishing fails`() async throws {
        let deletedFileIDs = LockedBox<[String]>([])
        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if url.contains("b2_authorize_account") {
                return (200, Data(#"{"authorizationToken":"auth","apiUrl":"https://api.b2.test","downloadUrl":"https://f.b2.test","allowed":{"bucketId":"bucket-123","bucketName":"photato-stage"}}"#.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data(#"{"uploadUrl":"https://up.b2.test/put","authorizationToken":"up-tok"}"#.utf8))
            }
            if url.contains("up.b2.test/put") {
                return (200, Data(#"{"fileId":"fid-fail","fileName":"stage.jpg"}"#.utf8))
            }
            if url.contains("b2_delete_file_version") {
                if let body = request.httpBody,
                   let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let fid = json["fileId"] as? String {
                    deletedFileIDs.mutate { $0.append(fid) }
                }
                return (200, Data(#"{}"#.utf8))
            }
            if url.contains("graph.instagram.com") {
                return (400, Data(#"{"error":{"message":"Invalid OAuth access token.","code":190}}"#.utf8))
            }
            return (404, Data())
        }

        let publisher = InstagramPublisher(transport: transport, pollIntervalNanoseconds: 1_000)
        await #expect(throws: InstagramPublishError.self) {
            _ = try await publisher.publish(
                jpegs: [Data("photo".utf8)],
                caption: "",
                instagram: sampleIG,
                b2: sampleB2
            ) { _ in }
        }
        #expect(deletedFileIDs.value == ["fid-fail"])
    }

    @Test func `automatically routes EAA Facebook Login tokens to graph.facebook.com for verification and publishing`() async throws {
        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if url.contains("b2_authorize_account") {
                return (200, Data(#"{"authorizationToken":"auth","apiUrl":"https://api.b2.test","downloadUrl":"https://f.b2.test","allowed":{"bucketId":"bucket-123","bucketName":"photato-stage"}}"#.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data(#"{"uploadUrl":"https://up.b2.test/put","authorizationToken":"up-tok"}"#.utf8))
            }
            if url.contains("up.b2.test/put") {
                return (200, Data(#"{"fileId":"fid-fb","fileName":"stage.jpg"}"#.utf8))
            }
            if url.contains("b2_delete_file_version") {
                return (200, Data(#"{}"#.utf8))
            }
            if url.contains("graph.facebook.com") && url.contains("/me/accounts") {
                return (200, Data(#"{"data":[{"instagram_business_account":{"id":"17841461554739005","username":"friendwithframes"}}]}"#.utf8))
            }
            if url.contains("graph.facebook.com") && url.contains("/17841461554739005/media_publish") {
                return (200, Data(#"{"id":"fb-published-1"}"#.utf8))
            }
            if url.contains("graph.facebook.com") && url.contains("/17841461554739005/media") {
                return (200, Data(#"{"id":"fb-container-1"}"#.utf8))
            }
            if url.contains("graph.facebook.com") && url.contains("fb-container-1") {
                return (200, Data(#"{"status_code":"FINISHED"}"#.utf8))
            }
            return (404, Data())
        }

        let publisher = InstagramPublisher(transport: transport, pollIntervalNanoseconds: 1_000)
        let profile = try await publisher.fetchProfile(accessToken: "EAA_TEST_TOKEN")
        #expect(profile.userID == "17841461554739005")
        #expect(profile.username == "friendwithframes")
        #expect(profile.apiBackend == .facebookGraph)

        let fbCreds = InstagramCredentials(
            accessToken: "EAA_TEST_TOKEN",
            userID: profile.userID,
            username: profile.username,
            apiBackend: profile.apiBackend
        )
        let mediaID = try await publisher.publish(
            jpegs: [Data("photo".utf8)],
            caption: "Shot on film",
            instagram: fbCreds,
            b2: sampleB2
        ) { _ in }
        #expect(mediaID == "fb-published-1")
    }

    @Test func `signs download URL automatically when Backblaze B2 bucket is private`() async throws {
        let transport = MockHTTPTransport { request in
            let url = request.url!.absoluteString
            if request.httpMethod == "HEAD" && url.contains("f005.backblazeb2.com") {
                return (401, Data(#"{"code":"unauthorized"}"#.utf8))
            }
            if url.contains("b2_authorize_account") {
                return (200, Data(#"{"authorizationToken":"auth","apiUrl":"https://api005.backblazeb2.com","downloadUrl":"https://f005.backblazeb2.com","allowed":{"bucketId":"bucket-123","bucketName":"photato-stage"}}"#.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data(#"{"uploadUrl":"https://pod.backblazeb2.com/upload","authorizationToken":"up-tok"}"#.utf8))
            }
            if url.contains("/upload") {
                return (200, Data(#"{"fileId":"fid-priv","fileName":"photato-stage/img.jpg"}"#.utf8))
            }
            if url.contains("b2_get_download_authorization") {
                return (200, Data(#"{"authorizationToken":"3_signed_token_xyz"}"#.utf8))
            }
            return (404, Data())
        }

        let b2 = BackblazeB2Client(transport: transport)
        let session = try await b2.authorize(keyID: "k", applicationKey: "s", bucketNameOverride: nil)
        let uploaded = try await b2.uploadJPEG(Data("jpeg".utf8), fileName: "photato-stage/img.jpg", session: session)
        #expect(uploaded.publicURL.absoluteString == "https://f005.backblazeb2.com/file/photato-stage/photato-stage/img.jpg?Authorization=3_signed_token_xyz")
    }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T
    init(_ value: T) { storage = value }
    var value: T { lock.withLock { storage } }
    @discardableResult
    func mutate<R>(_ body: (inout T) -> R) -> R {
        lock.withLock { body(&storage) }
    }
}

import Foundation
import Testing
@testable import PhotatoCore

private final class SchedulerMockTransport: HTTPTransport, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) throws -> (Int, Data)
    init(handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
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

@Suite("Scheduled Instagram Publishing & Cloudflare Client")
struct ScheduledPublishingTests {
    private let schedulerCreds = SchedulerCredentials(
        workerURL: "https://photato-scheduler.example.workers.dev/",
        apiKey: "test-secret-key"
    )
    private let b2Creds = BackblazeB2Credentials(
        keyID: "key123",
        applicationKey: "app456",
        bucketID: "bucket-1",
        bucketName: "photato-stage"
    )

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotatoSchedulerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func `persists scheduled posts per file and merges across stores`() throws {
        let dirA = try makeTempDir()
        let dirB = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storeA = GalleryStore(rootURL: dirA)
        let storeB = GalleryStore(rootURL: dirB)

        let photoID = UUID()
        let scheduled = ScheduledInstagramPost(
            id: "sched-abc",
            scheduledAt: Date(timeIntervalSince1970: 1_800_000_000),
            caption: "Sunset on the ridge",
            username: "friendwithframes",
            mediaType: "IMAGE",
            sourcePostID: nil,
            sourcePhotoIDs: [photoID],
            stagedFiles: [ScheduledStagedFile(fileId: "f1", fileName: "photato-scheduled/sched-abc-01.jpg")],
            status: .scheduled,
            createdAt: Date(timeIntervalSince1970: 1_799_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_799_000_000)
        )

        try storeA.saveScheduledPost(scheduled)
        let loadedA = try storeA.loadScheduledPosts()
        #expect(loadedA.count == 1)
        #expect(loadedA.first == scheduled)

        _ = try storeB.mergeFrom(source: storeA)
        let loadedB = try storeB.loadScheduledPosts()
        #expect(loadedB.count == 1)
        #expect(loadedB.first?.caption == "Sunset on the ridge")

        try storeA.deleteScheduledPost(id: "sched-abc")
        #expect(try storeA.loadScheduledPosts().isEmpty)
    }

    @Test func `verifies worker health and sends bearer authorization`() async throws {
        let transport = SchedulerMockTransport { request in
            #expect(request.url?.absoluteString == "https://photato-scheduler.example.workers.dev/health")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret-key")
            return (200, Data("""
            {
              "ok": true,
              "instagramConfigured": true,
              "b2Configured": true,
              "apiBackend": "facebookGraph"
            }
            """.utf8))
        }

        let client = CloudflareSchedulerClient(transport: transport)
        let health = try await client.verifyHealth(credentials: schedulerCreds)
        #expect(health.ok == true)
        #expect(health.instagramConfigured == true)
        #expect(health.b2Configured == true)
    }

    @Test func `uploads to B2 and registers scheduled post on Cloudflare Worker`() async throws {
        let photoID = UUID()
        let transport = SchedulerMockTransport { request in
            let url = request.url!.absoluteString
            if url.contains("b2_authorize_account") {
                return (200, Data("""
                {
                  "accountId": "acc1",
                  "authorizationToken": "b2-tok",
                  "apiUrl": "https://api005.backblazeb2.com",
                  "downloadUrl": "https://f005.backblazeb2.com",
                  "allowed": { "bucketId": "bucket-1", "bucketName": "photato-stage" }
                }
                """.utf8))
            }
            if url.contains("b2_get_upload_url") {
                return (200, Data("""
                { "uploadUrl": "https://pod.backblazeb2.com/upload", "authorizationToken": "up-tok" }
                """.utf8))
            }
            if url.contains("pod.backblazeb2.com/upload") {
                return (200, Data("""
                { "fileId": "b2-file-1", "fileName": "photato-scheduled/test-01.jpg" }
                """.utf8))
            }
            if request.httpMethod == "HEAD" {
                return (200, Data())
            }
            if url.hasSuffix("/schedules") && request.httpMethod == "POST" {
                return (201, Data("""
                {
                  "schedule": {
                    "id": "sched-999",
                    "scheduledAt": "2027-01-05T16:00:00.000Z",
                    "caption": "Morning light",
                    "username": "friendwithframes",
                    "mediaType": "IMAGE",
                    "sourcePostID": null,
                    "sourcePhotoIDs": ["\(photoID.uuidString)"],
                    "stagedFiles": [{ "fileId": "b2-file-1", "fileName": "photato-scheduled/test-01.jpg" }],
                    "status": "scheduled",
                    "createdAt": "2027-01-01T10:00:00.000Z",
                    "updatedAt": "2027-01-01T10:00:00.000Z",
                    "publishedMediaID": null,
                    "permalink": null,
                    "remoteImageURL": null,
                    "publishedAt": null,
                    "lastError": null
                  }
                }
                """.utf8))
            }
            return (404, Data())
        }

        let client = CloudflareSchedulerClient(transport: transport)
        let targetDate = Date(timeIntervalSince1970: 1_799_164_800)
        let created = try await client.schedulePost(
            jpegs: [Data([0xFF, 0xD8, 0xFF])],
            scheduledAt: targetDate,
            caption: "Morning light",
            username: "friendwithframes",
            sourcePostID: nil,
            sourcePhotoIDs: [photoID],
            b2: b2Creds,
            scheduler: schedulerCreds
        ) { _ in }

        #expect(created.id == "sched-999")
        #expect(created.status == .scheduled)
        #expect(created.sourcePhotoIDs == [photoID])
        #expect(created.stagedFiles.count == 1)
    }

    @Test func `lists, edits, publishes now, and cancels scheduled posts`() async throws {
        let transport = SchedulerMockTransport { request in
            let url = request.url!.absoluteString
            if request.httpMethod == "GET" && url.hasSuffix("/schedules") {
                return (200, Data("""
                {
                  "schedules": [
                    {
                      "id": "sched-1",
                      "scheduledAt": "2027-01-05T16:00:00.000Z",
                      "caption": "Draft",
                      "username": "friendwithframes",
                      "mediaType": "IMAGE",
                      "sourcePostID": null,
                      "sourcePhotoIDs": [],
                      "stagedFiles": [{ "fileId": "f1", "fileName": "a.jpg" }],
                      "status": "scheduled",
                      "createdAt": "2027-01-01T10:00:00.000Z",
                      "updatedAt": "2027-01-01T10:00:00.000Z"
                    }
                  ]
                }
                """.utf8))
            }
            if request.httpMethod == "PATCH" && url.hasSuffix("/schedules/sched-1") {
                return (200, Data("""
                {
                  "schedule": {
                    "id": "sched-1",
                    "scheduledAt": "2027-01-06T18:00:00.000Z",
                    "caption": "Updated caption",
                    "username": "friendwithframes",
                    "mediaType": "IMAGE",
                    "sourcePostID": null,
                    "sourcePhotoIDs": [],
                    "stagedFiles": [{ "fileId": "f1", "fileName": "a.jpg" }],
                    "status": "scheduled",
                    "createdAt": "2027-01-01T10:00:00.000Z",
                    "updatedAt": "2027-01-01T11:00:00.000Z"
                  }
                }
                """.utf8))
            }
            if request.httpMethod == "POST" && url.hasSuffix("/schedules/sched-1/publish-now") {
                return (200, Data("""
                {
                  "schedule": {
                    "id": "sched-1",
                    "scheduledAt": "2027-01-06T18:00:00.000Z",
                    "caption": "Updated caption",
                    "username": "friendwithframes",
                    "mediaType": "IMAGE",
                    "sourcePostID": null,
                    "sourcePhotoIDs": [],
                    "stagedFiles": [],
                    "status": "published",
                    "createdAt": "2027-01-01T10:00:00.000Z",
                    "updatedAt": "2027-01-01T11:05:00.000Z",
                    "publishedMediaID": "ig-777",
                    "permalink": "https://www.instagram.com/p/NOW777/",
                    "publishedAt": "2027-01-01T11:05:00.000Z"
                  }
                }
                """.utf8))
            }
            if request.httpMethod == "DELETE" && url.hasSuffix("/schedules/sched-1") {
                return (200, Data("""
                { "ok": true, "deleted": "sched-1" }
                """.utf8))
            }
            return (404, Data())
        }

        let client = CloudflareSchedulerClient(transport: transport)
        let list = try await client.listSchedules(credentials: schedulerCreds)
        #expect(list.count == 1)

        let updated = try await client.updateSchedule(
            id: "sched-1",
            scheduledAt: Date(timeIntervalSince1970: 1_799_258_400),
            caption: "Updated caption",
            credentials: schedulerCreds
        )
        #expect(updated.caption == "Updated caption")

        let published = try await client.publishNow(id: "sched-1", credentials: schedulerCreds)
        #expect(published.status == .published)
        #expect(published.publishedMediaID == "ig-777")

        try await client.cancelSchedule(id: "sched-1", credentials: schedulerCreds)
    }
}

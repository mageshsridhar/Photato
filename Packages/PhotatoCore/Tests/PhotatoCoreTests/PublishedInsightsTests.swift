import Foundation
import Testing
@testable import PhotatoCore

private final class InsightsMockTransport: HTTPTransport, @unchecked Sendable {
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

@Suite("Published Posts Tracking & Instagram Insights")
struct PublishedInsightsTests {
    private let fbCreds = InstagramCredentials(
        accessToken: "EAA_TOKEN",
        userID: "17841461554739005",
        username: "friendwithframes",
        apiBackend: .facebookGraph
    )

    private func makeTempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotatoInsightsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func `persists published posts per media ID and merges them across stores`() throws {
        let dirA = try makeTempDir()
        let dirB = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let storeA = GalleryStore(rootURL: dirA)
        let storeB = GalleryStore(rootURL: dirB)

        let photoID = UUID()
        let insights = InstagramPostInsights(
            views: 1240,
            reach: 820,
            likes: 96,
            comments: 8,
            saved: 24,
            shares: 11,
            totalInteractions: 139,
            fetchedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )
        let post = PublishedInstagramPost(
            id: "180999888777",
            username: "friendwithframes",
            caption: "Dusk over Marin",
            mediaType: "IMAGE",
            permalink: "https://www.instagram.com/p/Cxyz123/",
            remoteImageURL: nil,
            publishedAt: Date(timeIntervalSince1970: 1_750_000_000),
            publishedFromPhotato: true,
            sourcePostID: nil,
            sourcePhotoIDs: [photoID],
            insights: insights
        )

        try storeA.savePublishedPost(post)
        let loadedA = try storeA.loadPublishedPosts()
        #expect(loadedA.count == 1)
        #expect(loadedA.first == post)
        #expect(FileManager.default.fileExists(atPath: dirA.appendingPathComponent("published/180999888777.json").path))

        // Merge into sync store B preserves published post too
        _ = try storeB.mergeFrom(source: storeA)
        let loadedB = try storeB.loadPublishedPosts()
        #expect(loadedB.count == 1)
        #expect(loadedB.first?.insights?.views == 1240)

        try storeA.deletePublishedPost(id: "180999888777")
        #expect(try storeA.loadPublishedPosts().isEmpty)
    }

    @Test func `fetches recent Instagram posts and parses ISO-8601 timestamps`() async throws {
        let transport = InsightsMockTransport { request in
            let url = request.url!.absoluteString
            #expect(url.contains("graph.facebook.com"))
            #expect(url.contains("/17841461554739005/media"))
            return (200, Data("""
            {
              "data": [
                {
                  "id": "180111",
                  "caption": "Morning fog",
                  "media_type": "CAROUSEL_ALBUM",
                  "media_url": "https://cdn.instagram.test/1.jpg",
                  "permalink": "https://www.instagram.com/p/ABC/",
                  "timestamp": "2027-01-01T18:30:00+0000",
                  "like_count": 42,
                  "comments_count": 5
                }
              ]
            }
            """.utf8))
        }

        let publisher = InstagramPublisher(transport: transport)
        let media = try await publisher.fetchRecentMedia(limit: 10, credentials: fbCreds)
        #expect(media.count == 1)
        #expect(media.first?.id == "180111")
        #expect(media.first?.mediaType == "CAROUSEL_ALBUM")
        #expect(media.first?.permalink == "https://www.instagram.com/p/ABC/")
        #expect(media.first?.likeCount == 42)
        #expect(media.first?.commentsCount == 5)
    }

    @Test func `fetches media insights and computes engagement rate`() async throws {
        let transport = InsightsMockTransport { request in
            let url = request.url!.absoluteString
            #expect(url.contains("/180111/insights"))
            return (200, Data("""
            {
              "data": [
                { "name": "views", "values": [{ "value": 2400 }] },
                { "name": "reach", "values": [{ "value": 1000 }] },
                { "name": "likes", "values": [{ "value": 120 }] },
                { "name": "comments", "values": [{ "value": 10 }] },
                { "name": "saved", "values": [{ "value": 35 }] },
                { "name": "shares", "values": [{ "value": 15 }] },
                { "name": "total_interactions", "values": [{ "value": 180 }] }
              ]
            }
            """.utf8))
        }

        let publisher = InstagramPublisher(transport: transport)
        let insights = try await publisher.fetchMediaInsights(
            mediaID: "180111",
            fallbackLikes: 120,
            fallbackComments: 10,
            credentials: fbCreds
        )
        #expect(insights.views == 2400)
        #expect(insights.reach == 1000)
        #expect(insights.likes == 120)
        #expect(insights.saved == 35)
        #expect(insights.shares == 15)
        #expect(insights.totalInteractions == 180)
        #expect(abs((insights.engagementRate ?? 0) - 0.18) < 0.0001)
    }

    @Test func `falls back cleanly when full insights metric list is unsupported on older media`() async throws {
        let transport = InsightsMockTransport { request in
            let url = request.url!.absoluteString
            if url.contains("likes,comments") {
                return (400, Data(#"{"error":{"message":"(#100) metric likes not supported for this media"}}"#.utf8))
            }
            return (200, Data("""
            {
              "data": [
                { "name": "views", "values": [{ "value": 500 }] },
                { "name": "reach", "values": [{ "value": 400 }] },
                { "name": "saved", "values": [{ "value": 12 }] },
                { "name": "shares", "values": [{ "value": 4 }] },
                { "name": "total_interactions", "values": [{ "value": 70 }] }
              ]
            }
            """.utf8))
        }

        let publisher = InstagramPublisher(transport: transport)
        let insights = try await publisher.fetchMediaInsights(
            mediaID: "180222",
            fallbackLikes: 50,
            fallbackComments: 4,
            credentials: fbCreds
        )
        #expect(insights.views == 500)
        #expect(insights.reach == 400)
        #expect(insights.likes == 50)
        #expect(insights.comments == 4)
        #expect(insights.saved == 12)
    }

    @Test func `fetches media comments including nested replies`() async throws {
        let transport = InsightsMockTransport { request in
            let url = request.url!.absoluteString
            #expect(url.contains("/180111/comments"))
            #expect(url.contains("replies"))
            return (200, Data("""
            {
              "data": [
                {
                  "id": "c1",
                  "username": "alex.shoots",
                  "text": "Love the light in this frame!",
                  "timestamp": "2027-01-01T19:05:00+0000",
                  "like_count": 3,
                  "replies": {
                    "data": [
                      {
                        "id": "r1",
                        "username": "friendwithframes",
                        "text": "Thank you!",
                        "timestamp": "2027-01-01T19:10:00+0000",
                        "like_count": 1
                      }
                    ]
                  }
                }
              ]
            }
            """.utf8))
        }

        let publisher = InstagramPublisher(transport: transport)
        let comments = try await publisher.fetchMediaComments(mediaID: "180111", credentials: fbCreds)
        #expect(comments.count == 1)
        #expect(comments.first?.username == "alex.shoots")
        #expect(comments.first?.text == "Love the light in this frame!")
        #expect(comments.first?.likeCount == 3)
        #expect(comments.first?.replies.count == 1)
        #expect(comments.first?.replies.first?.username == "friendwithframes")
        #expect(comments.first?.replies.first?.text == "Thank you!")
    }
}

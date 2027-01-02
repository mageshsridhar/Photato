import Foundation
import Testing
@testable import PhotatoCore

@Suite("Non-Destructive Versioned Gallery Store")
struct GalleryStoreTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotatoTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func `returns empty list for fresh store directory`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        #expect(try store.loadItems().isEmpty)
    }

    @Test func `saves and reloads framed photo with exact original bytes and edit state`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let originalBytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03, 0x04])
        let thumbBytes = Data([0xAA, 0xBB, 0xCC])
        let item = FramedPhoto(
            metadata: PhotoMetadata(device: "iPhone 16 Pro", lens: "24mm", aperture: "ƒ/1.8", shutterSpeed: "1/2400s", iso: "ISO 64"),
            crop: CropState(zoom: 1.45, panX: -0.25, panY: 0.4),
            mat: .paper
        )

        let saved = try store.save(originalData: originalBytes, item: item, thumbnailData: thumbBytes)
        let loaded = try store.loadItems()

        #expect(loaded.count == 1)
        #expect(loaded.first == saved)
        #expect(try store.originalData(for: saved) == originalBytes)
        #expect(try Data(contentsOf: store.thumbnailURL(for: saved)) == thumbBytes)
    }

    @Test func `non-destructive update preserves original image bytes while updating crop, mat, and metadata`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let originalBytes = Data("original-camera-file".utf8)
        let initial = try store.save(
            originalData: originalBytes,
            item: FramedPhoto(
                metadata: PhotoMetadata(device: "Sony A7 IV", lens: "35mm", aperture: "ƒ/2.0", shutterSpeed: "1/1250s", iso: "ISO 100"),
                crop: .identity,
                mat: .white
            ),
            thumbnailData: Data("thumb-v1".utf8)
        )

        var edited = initial
        edited.mat = .dark
        edited.crop = CropState(zoom: 1.8, panX: 0.3, panY: -0.2)
        edited.metadata.lens = "50mm"

        let updated = try store.update(item: edited, thumbnailData: Data("thumb-v2".utf8))
        let loaded = try store.loadItems()

        #expect(loaded.count == 1)
        #expect(loaded.first?.mat == .dark)
        #expect(loaded.first?.crop == CropState(zoom: 1.8, panX: 0.3, panY: -0.2))
        #expect(loaded.first?.metadata.lens == "50mm")
        #expect(try store.originalData(for: updated) == originalBytes)
        #expect(try Data(contentsOf: store.thumbnailURL(for: updated)) == Data("thumb-v2".utf8))
    }

    @Test func `delete removes catalog entry and associated disk files`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let saved = try store.save(
            originalData: Data("orig".utf8),
            item: FramedPhoto(metadata: .empty, crop: .identity, mat: .white),
            thumbnailData: Data("thumb".utf8)
        )

        try store.delete(id: saved.id)
        #expect(try store.loadItems().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.originalURL(for: saved).path))
        #expect(!FileManager.default.fileExists(atPath: store.thumbnailURL(for: saved).path))
    }

    @Test func `decodes v1 schema envelope and migrates gracefully when optional fields are absent`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let legacyJSON = """
        {
          "schemaVersion": 1,
          "items": [
            {
              "id": "11111111-2222-3333-4444-555555555555",
              "createdAt": 1700000000,
              "updatedAt": 1700000100,
              "originalFilename": "11111111-2222-3333-4444-555555555555.dat",
              "thumbnailFilename": "11111111-2222-3333-4444-555555555555.jpg",
              "metadata": {
                "device": "Leica Q3",
                "lens": "28mm",
                "aperture": "ƒ/1.7",
                "shutterSpeed": "1/60s",
                "iso": "ISO 1600"
              },
              "crop": { "zoom": 1.0, "panX": 0.0, "panY": 0.0 },
              "mat": "dark"
            }
          ]
        }
        """
        let catalogURL = dir.appendingPathComponent("gallery.json")
        try Data(legacyJSON.utf8).write(to: catalogURL)

        let store = GalleryStore(rootURL: dir)
        let catalog = try store.loadCatalog()
        #expect(catalog.items.count == 1)
        #expect(catalog.posts.isEmpty)
        #expect(catalog.items.first?.metadata.device == "Leica Q3")
        #expect(catalog.items.first?.metadata.deviceKindOverride == nil)
        #expect(catalog.items.first?.metadata.resolvedDeviceKind == .camera)
        #expect(catalog.items.first?.mat == .dark)
    }

    @Test func `creates, renames, reorders, and reloads named photo posts`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let p1 = try store.save(originalData: Data("1".utf8), item: FramedPhoto(metadata: PhotoMetadata(device: "Sony A7 IV", lens: "35mm", aperture: "", shutterSpeed: "", iso: "")), thumbnailData: Data("t1".utf8))
        let p2 = try store.save(originalData: Data("2".utf8), item: FramedPhoto(metadata: PhotoMetadata(device: "Sony A7 IV", lens: "50mm", aperture: "", shutterSpeed: "", iso: "")), thumbnailData: Data("t2".utf8))
        let p3 = try store.save(originalData: Data("3".utf8), item: FramedPhoto(metadata: PhotoMetadata(device: "Sony A7 IV", lens: "85mm", aperture: "", shutterSpeed: "", iso: "")), thumbnailData: Data("t3".utf8))

        let post = try store.createPost(name: "  Coastal Dusk  ", photoIDs: [p1.id, p2.id])
        #expect(post.name == "Coastal Dusk")
        #expect(post.photoIDs == [p1.id, p2.id])

        let renamed = try store.renamePost(id: post.id, name: "Big Sur Roll")
        #expect(renamed.name == "Big Sur Roll")

        let reordered = try store.updatePostPhotos(id: post.id, photoIDs: [p2.id, p3.id, p1.id])
        #expect(reordered.photoIDs == [p2.id, p3.id, p1.id])

        let reloaded = try store.loadCatalog()
        #expect(reloaded.posts.count == 1)
        #expect(reloaded.posts.first?.name == "Big Sur Roll")
        #expect(reloaded.posts.first?.photoIDs == [p2.id, p3.id, p1.id])
    }

    @Test func `ungrouping preserves photos while deleting a post removes its photos and files`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let p1 = try store.save(originalData: Data("1".utf8), item: FramedPhoto(metadata: .empty), thumbnailData: Data("t1".utf8))
        let p2 = try store.save(originalData: Data("2".utf8), item: FramedPhoto(metadata: .empty), thumbnailData: Data("t2".utf8))
        let p3 = try store.save(originalData: Data("3".utf8), item: FramedPhoto(metadata: .empty), thumbnailData: Data("t3".utf8))

        let postA = try store.createPost(name: "Keep Photos", photoIDs: [p1.id, p2.id])
        try store.ungroupPost(id: postA.id)

        let afterUngroup = try store.loadCatalog()
        #expect(afterUngroup.posts.isEmpty)
        #expect(afterUngroup.items.count == 3)

        let postB = try store.createPost(name: "Delete All", photoIDs: [p1.id, p2.id])
        try store.deletePost(id: postB.id)

        let afterDelete = try store.loadCatalog()
        #expect(afterDelete.posts.isEmpty)
        #expect(afterDelete.items.map(\.id) == [p3.id])
        #expect(!FileManager.default.fileExists(atPath: store.originalURL(for: p1).path))
        #expect(!FileManager.default.fileExists(atPath: store.originalURL(for: p2).path))
        #expect(FileManager.default.fileExists(atPath: store.originalURL(for: p3).path))
    }

    @Test func `deleting a photo removes it from its post and cleans up empty posts`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let p1 = try store.save(originalData: Data("1".utf8), item: FramedPhoto(metadata: .empty), thumbnailData: nil)
        let p2 = try store.save(originalData: Data("2".utf8), item: FramedPhoto(metadata: .empty), thumbnailData: nil)

        let post = try store.createPost(name: "Duo", photoIDs: [p1.id, p2.id])
        try store.delete(id: p1.id)

        var catalog = try store.loadCatalog()
        #expect(catalog.posts.first?.id == post.id)
        #expect(catalog.posts.first?.photoIDs == [p2.id])

        try store.delete(id: p2.id)
        catalog = try store.loadCatalog()
        #expect(catalog.posts.isEmpty)
        #expect(catalog.items.isEmpty)
    }

    @Test func `stores each item and post in its own JSON file so independent edits never conflict`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GalleryStore(rootURL: dir)
        let p1 = try store.save(
            originalData: Data("photo-a".utf8),
            item: FramedPhoto(metadata: PhotoMetadata(device: "iPhone 16 Pro", lens: "24mm", aperture: "", shutterSpeed: "", iso: "")),
            thumbnailData: Data("thumb-a".utf8)
        )
        let p2 = try store.save(
            originalData: Data("photo-b".utf8),
            item: FramedPhoto(metadata: PhotoMetadata(device: "Sony A7 IV", lens: "35mm", aperture: "", shutterSpeed: "", iso: "")),
            thumbnailData: Data("thumb-b".utf8)
        )
        let post = try store.createPost(name: "Sync Test", photoIDs: [p1.id, p2.id])

        let item1File = dir.appendingPathComponent("items/\(p1.id.uuidString).json")
        let item2File = dir.appendingPathComponent("items/\(p2.id.uuidString).json")
        let postFile = dir.appendingPathComponent("posts/\(post.id.uuidString).json")

        #expect(FileManager.default.fileExists(atPath: item1File.path))
        #expect(FileManager.default.fileExists(atPath: item2File.path))
        #expect(FileManager.default.fileExists(atPath: postFile.path))

        // Updating photo A only touches photo A's file, leaving photo B intact
        var edited = p1
        edited.metadata.lens = "48mm"
        _ = try store.update(item: edited, thumbnailData: Data("thumb-a-v2".utf8))

        let reloaded = try store.loadCatalog()
        #expect(reloaded.items.count == 2)
        #expect(reloaded.items.first(where: { $0.id == p1.id })?.metadata.lens == "48mm")
        #expect(reloaded.items.first(where: { $0.id == p2.id })?.metadata.lens == "35mm")
        #expect(reloaded.posts.first?.id == post.id)
    }

    @Test func `migrating legacy gallery.json keeps deleted items deleted on subsequent reloads`() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let itemID = UUID()
        let legacyJSON = """
        {
          "schemaVersion": 2,
          "items": [
            {
              "id": "\(itemID.uuidString)",
              "createdAt": 1700000000,
              "updatedAt": 1700000100,
              "originalFilename": "\(itemID.uuidString).dat",
              "thumbnailFilename": "\(itemID.uuidString).jpg",
              "metadata": {
                "device": "Fujifilm X100VI",
                "lens": "35mm",
                "aperture": "ƒ/2.0",
                "shutterSpeed": "1/500s",
                "iso": "ISO 160"
              },
              "crop": { "zoom": 1.0, "panX": 0.0, "panY": 0.0 },
              "mat": "white"
            }
          ],
          "posts": []
        }
        """
        try Data(legacyJSON.utf8).write(to: dir.appendingPathComponent("gallery.json"))

        let store = GalleryStore(rootURL: dir)
        let firstLoad = try store.loadCatalog()
        #expect(firstLoad.items.count == 1)

        try store.delete(id: itemID)
        let afterDelete = try store.loadCatalog()
        #expect(afterDelete.items.isEmpty)
    }

    @Test func `merging local gallery into an existing sync folder preserves both local and remote photos`() throws {
        let localDir = try makeTempDirectory()
        let cloudDir = try makeTempDirectory()
        defer {
            try? FileManager.default.removeItem(at: localDir)
            try? FileManager.default.removeItem(at: cloudDir)
        }

        let localStore = GalleryStore(rootURL: localDir)
        let cloudStore = GalleryStore(rootURL: cloudDir)

        let localPhoto = try localStore.save(
            originalData: Data("local-orig".utf8),
            item: FramedPhoto(metadata: PhotoMetadata(device: "iPhone 17 Pro", lens: "24mm", aperture: "", shutterSpeed: "", iso: "")),
            thumbnailData: Data("local-thumb".utf8)
        )
        let localPost = try localStore.createPost(name: "Local Trip", photoIDs: [localPhoto.id])

        let cloudPhoto = try cloudStore.save(
            originalData: Data("cloud-orig".utf8),
            item: FramedPhoto(metadata: PhotoMetadata(device: "Leica Q3", lens: "28mm", aperture: "", shutterSpeed: "", iso: "")),
            thumbnailData: Data("cloud-thumb".utf8)
        )

        let mergedCount = try cloudStore.mergeFrom(source: localStore)
        #expect(mergedCount == 1)

        // Running merge a second time is idempotent (no duplicates)
        let secondMerge = try cloudStore.mergeFrom(source: localStore)
        #expect(secondMerge == 0)

        let catalog = try cloudStore.loadCatalog()
        #expect(Set(catalog.items.map(\.id)) == Set([localPhoto.id, cloudPhoto.id]))
        #expect(catalog.posts.first?.id == localPost.id)
        #expect(try cloudStore.originalData(for: localPhoto) == Data("local-orig".utf8))
        #expect(try cloudStore.originalData(for: cloudPhoto) == Data("cloud-orig".utf8))
        #expect(try Data(contentsOf: cloudStore.thumbnailURL(for: localPhoto)) == Data("local-thumb".utf8))
    }
}

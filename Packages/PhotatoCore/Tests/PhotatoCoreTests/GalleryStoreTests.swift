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
        let items = try store.loadItems()
        #expect(items.count == 1)
        #expect(items.first?.metadata.device == "Leica Q3")
        #expect(items.first?.metadata.deviceKindOverride == nil)
        #expect(items.first?.metadata.resolvedDeviceKind == .camera)
        #expect(items.first?.mat == .dark)
    }
}

import Foundation

public enum GalleryStoreError: Error, Equatable, Sendable {
    case itemNotFound(UUID)
}

/// Local non-destructive gallery persistence backed by versioned JSON + original/thumbnail files.
public struct GalleryStore: Sendable {
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL
    }

    public static func defaultRootURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Photato/Gallery", isDirectory: true)
    }

    private var catalogURL: URL { rootURL.appendingPathComponent("gallery.json") }
    private var originalsDirectory: URL { rootURL.appendingPathComponent("originals", isDirectory: true) }
    private var thumbnailsDirectory: URL { rootURL.appendingPathComponent("thumbnails", isDirectory: true) }

    public func originalURL(for item: FramedPhoto) -> URL {
        originalsDirectory.appendingPathComponent(item.originalFilename)
    }

    public func thumbnailURL(for item: FramedPhoto) -> URL {
        thumbnailsDirectory.appendingPathComponent(item.thumbnailFilename)
    }

    public func loadItems() throws -> [FramedPhoto] {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            return []
        }
        let data = try Data(contentsOf: catalogURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let envelope = try decoder.decode(GalleryEnvelope.self, from: data)
        return envelope.items.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    public func save(
        originalData: Data,
        item: FramedPhoto,
        thumbnailData: Data?
    ) throws -> FramedPhoto {
        try ensureDirectories()

        let origURL = originalURL(for: item)
        if !FileManager.default.fileExists(atPath: origURL.path) {
            try originalData.write(to: origURL, options: .atomic)
        }
        if let thumbnailData {
            try thumbnailData.write(to: thumbnailURL(for: item), options: .atomic)
        }

        var items = try loadItems()
        var persisted = item
        persisted.crop = item.crop.clamped()
        persisted.updatedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        items.removeAll { $0.id == persisted.id }
        items.insert(persisted, at: 0)
        try writeCatalog(items)
        return persisted
    }

    @discardableResult
    public func update(
        item: FramedPhoto,
        thumbnailData: Data?
    ) throws -> FramedPhoto {
        try ensureDirectories()
        var items = try loadItems()
        guard let index = items.firstIndex(where: { $0.id == item.id }) else {
            throw GalleryStoreError.itemNotFound(item.id)
        }

        if let thumbnailData {
            try thumbnailData.write(to: thumbnailURL(for: item), options: .atomic)
        }

        var updated = item
        updated.crop = item.crop.clamped()
        updated.updatedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        items[index] = updated
        items.sort { $0.updatedAt > $1.updatedAt }
        try writeCatalog(items)
        return updated
    }

    public func delete(id: UUID) throws {
        var items = try loadItems()
        guard let existing = items.first(where: { $0.id == id }) else { return }

        items.removeAll { $0.id == id }
        try writeCatalog(items)

        let fm = FileManager.default
        if fm.fileExists(atPath: originalURL(for: existing).path) {
            try? fm.removeItem(at: originalURL(for: existing))
        }
        if fm.fileExists(atPath: thumbnailURL(for: existing).path) {
            try? fm.removeItem(at: thumbnailURL(for: existing))
        }
    }

    public func originalData(for item: FramedPhoto) throws -> Data {
        try Data(contentsOf: originalURL(for: item))
    }

    private func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    private func writeCatalog(_ items: [FramedPhoto]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(GalleryEnvelope(items: items))
        try data.write(to: catalogURL, options: .atomic)
    }
}

import Foundation

public enum GalleryStoreError: Error, Equatable, Sendable {
    case itemNotFound(UUID)
    case postNotFound(UUID)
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

    public func loadCatalog() throws -> GalleryCatalog {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            return GalleryCatalog()
        }
        let data = try Data(contentsOf: catalogURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let envelope = try decoder.decode(GalleryEnvelope.self, from: data)

        let items = envelope.items.sorted { $0.updatedAt > $1.updatedAt }
        let validIDs = Set(items.map(\.id))
        let posts = envelope.posts
            .map { post in
                var cleaned = post
                cleaned.photoIDs = post.photoIDs.filter { validIDs.contains($0) }
                return cleaned
            }
            .filter { !$0.photoIDs.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }

        return GalleryCatalog(items: items, posts: posts)
    }

    public func loadItems() throws -> [FramedPhoto] {
        try loadCatalog().items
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

        var catalog = try loadCatalog()
        var persisted = item
        persisted.crop = item.crop.clamped()
        persisted.updatedAt = normalizedNow()
        catalog.items.removeAll { $0.id == persisted.id }
        catalog.items.insert(persisted, at: 0)
        try writeCatalog(catalog)
        return persisted
    }

    @discardableResult
    public func update(
        item: FramedPhoto,
        thumbnailData: Data?
    ) throws -> FramedPhoto {
        try ensureDirectories()
        var catalog = try loadCatalog()
        guard let index = catalog.items.firstIndex(where: { $0.id == item.id }) else {
            throw GalleryStoreError.itemNotFound(item.id)
        }

        if let thumbnailData {
            try thumbnailData.write(to: thumbnailURL(for: item), options: .atomic)
        }

        var updated = item
        updated.crop = item.crop.clamped()
        updated.updatedAt = normalizedNow()
        catalog.items[index] = updated
        catalog.items.sort { $0.updatedAt > $1.updatedAt }

        if let postIdx = catalog.posts.firstIndex(where: { $0.photoIDs.contains(item.id) }) {
            catalog.posts[postIdx].updatedAt = updated.updatedAt
            catalog.posts.sort { $0.updatedAt > $1.updatedAt }
        }

        try writeCatalog(catalog)
        return updated
    }

    public func delete(id: UUID) throws {
        var catalog = try loadCatalog()
        guard let existing = catalog.items.first(where: { $0.id == id }) else { return }

        catalog.items.removeAll { $0.id == id }
        for idx in catalog.posts.indices {
            catalog.posts[idx].photoIDs.removeAll { $0 == id }
        }
        catalog.posts.removeAll { $0.photoIDs.isEmpty }
        try writeCatalog(catalog)
        removeFiles(for: existing)
    }

    // MARK: - Post Groups

    @discardableResult
    public func createPost(id: UUID = UUID(), name: String, photoIDs: [UUID]) throws -> PhotoPost {
        try ensureDirectories()
        var catalog = try loadCatalog()
        let validIDs = Set(catalog.items.map(\.id))
        let deduped = deduplicated(photoIDs.filter { validIDs.contains($0) })

        // Ensure each photo belongs to at most one post
        let claimed = Set(deduped)
        for idx in catalog.posts.indices {
            catalog.posts[idx].photoIDs.removeAll { claimed.contains($0) }
        }
        catalog.posts.removeAll { $0.photoIDs.isEmpty }

        let now = normalizedNow()
        let post = PhotoPost(id: id, name: name, createdAt: now, updatedAt: now, photoIDs: deduped)
        catalog.posts.insert(post, at: 0)
        try writeCatalog(catalog)
        return post
    }

    @discardableResult
    public func renamePost(id: UUID, name: String) throws -> PhotoPost {
        var catalog = try loadCatalog()
        guard let idx = catalog.posts.firstIndex(where: { $0.id == id }) else {
            throw GalleryStoreError.postNotFound(id)
        }
        catalog.posts[idx].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        catalog.posts[idx].updatedAt = normalizedNow()
        let updated = catalog.posts[idx]
        catalog.posts.sort { $0.updatedAt > $1.updatedAt }
        try writeCatalog(catalog)
        return updated
    }

    @discardableResult
    public func updatePostPhotos(id: UUID, photoIDs: [UUID]) throws -> PhotoPost {
        var catalog = try loadCatalog()
        guard let idx = catalog.posts.firstIndex(where: { $0.id == id }) else {
            throw GalleryStoreError.postNotFound(id)
        }
        let validIDs = Set(catalog.items.map(\.id))
        let cleaned = deduplicated(photoIDs.filter { validIDs.contains($0) })
        let claimed = Set(cleaned)

        for other in catalog.posts.indices where catalog.posts[other].id != id {
            catalog.posts[other].photoIDs.removeAll { claimed.contains($0) }
        }
        catalog.posts[idx].photoIDs = cleaned
        catalog.posts[idx].updatedAt = normalizedNow()
        let updated = catalog.posts[idx]
        catalog.posts.removeAll { $0.photoIDs.isEmpty }
        catalog.posts.sort { $0.updatedAt > $1.updatedAt }
        try writeCatalog(catalog)
        return updated
    }

    public func ungroupPost(id: UUID) throws {
        var catalog = try loadCatalog()
        catalog.posts.removeAll { $0.id == id }
        try writeCatalog(catalog)
    }

    public func deletePost(id: UUID) throws {
        var catalog = try loadCatalog()
        guard let post = catalog.posts.first(where: { $0.id == id }) else { return }

        let targetIDs = Set(post.photoIDs)
        let removedItems = catalog.items.filter { targetIDs.contains($0.id) }
        catalog.items.removeAll { targetIDs.contains($0.id) }
        catalog.posts.removeAll { $0.id == id }
        try writeCatalog(catalog)

        for item in removedItems {
            removeFiles(for: item)
        }
    }

    public func originalData(for item: FramedPhoto) throws -> Data {
        try Data(contentsOf: originalURL(for: item))
    }

    private func normalizedNow() -> Date {
        Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
    }

    private func deduplicated(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func removeFiles(for item: FramedPhoto) {
        let fm = FileManager.default
        if fm.fileExists(atPath: originalURL(for: item).path) {
            try? fm.removeItem(at: originalURL(for: item))
        }
        if fm.fileExists(atPath: thumbnailURL(for: item).path) {
            try? fm.removeItem(at: thumbnailURL(for: item))
        }
    }

    private func ensureDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
    }

    private func writeCatalog(_ catalog: GalleryCatalog) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(GalleryEnvelope(items: catalog.items, posts: catalog.posts))
        try data.write(to: catalogURL, options: .atomic)
    }
}

import Foundation

public enum GalleryStoreError: Error, Equatable, Sendable {
    case itemNotFound(UUID)
    case postNotFound(UUID)
}

/// Local & iCloud-Drive-safe non-destructive gallery persistence.
///
/// Stores each `FramedPhoto` in `items/<uuid>.json` and each `PhotoPost` in `posts/<uuid>.json`
/// so independent edits across iPhone, iPad, and Mac never overwrite each other during iCloud Drive sync.
/// Automatically migrates legacy v1/v2 `gallery.json` files non-destructively on first load.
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

    private var legacyCatalogURL: URL { rootURL.appendingPathComponent("gallery.json") }
    private var migratedCatalogBackupURL: URL { rootURL.appendingPathComponent("gallery.v2.migrated.json") }
    private var itemsDirectory: URL { rootURL.appendingPathComponent("items", isDirectory: true) }
    private var postsDirectory: URL { rootURL.appendingPathComponent("posts", isDirectory: true) }
    private var originalsDirectory: URL { rootURL.appendingPathComponent("originals", isDirectory: true) }
    private var thumbnailsDirectory: URL { rootURL.appendingPathComponent("thumbnails", isDirectory: true) }
    private var publishedDirectory: URL { rootURL.appendingPathComponent("published", isDirectory: true) }
    private var scheduledDirectory: URL { rootURL.appendingPathComponent("scheduled", isDirectory: true) }

    public func originalURL(for item: FramedPhoto) -> URL {
        originalsDirectory.appendingPathComponent(item.originalFilename)
    }

    public func thumbnailURL(for item: FramedPhoto) -> URL {
        thumbnailsDirectory.appendingPathComponent(item.thumbnailFilename)
    }

    private func itemFileURL(id: UUID) -> URL {
        itemsDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    private func postFileURL(id: UUID) -> URL {
        postsDirectory.appendingPathComponent("\(id.uuidString).json")
    }

    private func publishedFileURL(id: String) -> URL {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let name = safe.isEmpty ? UUID().uuidString : safe
        return publishedDirectory.appendingPathComponent("\(name).json")
    }

    private func scheduledFileURL(id: String) -> URL {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let name = safe.isEmpty ? UUID().uuidString : safe
        return scheduledDirectory.appendingPathComponent("\(name).json")
    }

    // MARK: - Loading & Migration

    public func loadCatalog() throws -> GalleryCatalog {
        try migrateLegacyCatalogIfNeeded()

        let items = loadDirectoryJSONs(in: itemsDirectory, as: FramedPhoto.self)
            .sorted { $0.updatedAt > $1.updatedAt }

        let validIDs = Set(items.map(\.id))
        let posts = loadDirectoryJSONs(in: postsDirectory, as: PhotoPost.self)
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

    // MARK: - Item CRUD

    @discardableResult
    public func save(
        originalData: Data,
        item: FramedPhoto,
        thumbnailData: Data?
    ) throws -> FramedPhoto {
        try ensureDirectories()
        try migrateLegacyCatalogIfNeeded()

        let origURL = originalURL(for: item)
        if !FileManager.default.fileExists(atPath: origURL.path) {
            try Self.coordinatedWrite(data: originalData, to: origURL)
        }
        if let thumbnailData {
            try Self.coordinatedWrite(data: thumbnailData, to: thumbnailURL(for: item))
        }

        var persisted = item
        persisted.crop = item.crop.clamped()
        persisted.updatedAt = normalizedNow()
        try writeJSON(persisted, to: itemFileURL(id: persisted.id))
        return persisted
    }

    @discardableResult
    public func update(
        item: FramedPhoto,
        thumbnailData: Data?
    ) throws -> FramedPhoto {
        try ensureDirectories()
        try migrateLegacyCatalogIfNeeded()

        let fileURL = itemFileURL(id: item.id)
        guard FileManager.default.fileExists(atPath: fileURL.path)
                || placeholderURLIfPresent(for: fileURL) != nil else {
            throw GalleryStoreError.itemNotFound(item.id)
        }

        if let thumbnailData {
            try Self.coordinatedWrite(data: thumbnailData, to: thumbnailURL(for: item))
        }

        var updated = item
        updated.crop = item.crop.clamped()
        updated.updatedAt = normalizedNow()
        try writeJSON(updated, to: fileURL)

        // Bump parent post's updatedAt so recently edited posts sort to the front across devices
        for var post in loadDirectoryJSONs(in: postsDirectory, as: PhotoPost.self) where post.photoIDs.contains(item.id) {
            post.updatedAt = updated.updatedAt
            try writeJSON(post, to: postFileURL(id: post.id))
        }

        return updated
    }

    public func delete(id: UUID) throws {
        try migrateLegacyCatalogIfNeeded()

        let fileURL = itemFileURL(id: id)
        if let existing: FramedPhoto = readJSON(at: fileURL) {
            Self.coordinatedRemove(at: fileURL)
            removeFiles(for: existing)
        }

        for var post in loadDirectoryJSONs(in: postsDirectory, as: PhotoPost.self) where post.photoIDs.contains(id) {
            post.photoIDs.removeAll { $0 == id }
            if post.photoIDs.isEmpty {
                Self.coordinatedRemove(at: postFileURL(id: post.id))
            } else {
                post.updatedAt = normalizedNow()
                try writeJSON(post, to: postFileURL(id: post.id))
            }
        }
    }

    // MARK: - Post Groups

    @discardableResult
    public func createPost(id: UUID = UUID(), name: String, photoIDs: [UUID]) throws -> PhotoPost {
        try ensureDirectories()
        try migrateLegacyCatalogIfNeeded()

        let validIDs = Set(loadDirectoryJSONs(in: itemsDirectory, as: FramedPhoto.self).map(\.id))
        let deduped = deduplicated(photoIDs.filter { validIDs.contains($0) })

        // Ensure each photo belongs to at most one post
        let claimed = Set(deduped)
        for var existingPost in loadDirectoryJSONs(in: postsDirectory, as: PhotoPost.self) {
            let before = existingPost.photoIDs.count
            existingPost.photoIDs.removeAll { claimed.contains($0) }
            if existingPost.photoIDs.count != before {
                if existingPost.photoIDs.isEmpty {
                    Self.coordinatedRemove(at: postFileURL(id: existingPost.id))
                } else {
                    existingPost.updatedAt = normalizedNow()
                    try writeJSON(existingPost, to: postFileURL(id: existingPost.id))
                }
            }
        }

        let now = normalizedNow()
        let post = PhotoPost(id: id, name: name, createdAt: now, updatedAt: now, photoIDs: deduped)
        try writeJSON(post, to: postFileURL(id: post.id))
        return post
    }

    @discardableResult
    public func renamePost(id: UUID, name: String) throws -> PhotoPost {
        try migrateLegacyCatalogIfNeeded()
        let fileURL = postFileURL(id: id)
        guard var post: PhotoPost = readJSON(at: fileURL) else {
            throw GalleryStoreError.postNotFound(id)
        }
        post.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        post.updatedAt = normalizedNow()
        try writeJSON(post, to: fileURL)
        return post
    }

    @discardableResult
    public func setPostPosted(id: UUID, isPosted: Bool) throws -> PhotoPost {
        try migrateLegacyCatalogIfNeeded()
        let fileURL = postFileURL(id: id)
        guard var post: PhotoPost = readJSON(at: fileURL) else {
            throw GalleryStoreError.postNotFound(id)
        }
        post.isPostedToInstagram = isPosted ? true : nil
        try writeJSON(post, to: fileURL)
        return post
    }

    @discardableResult
    public func updatePostPhotos(id: UUID, photoIDs: [UUID]) throws -> PhotoPost {
        try migrateLegacyCatalogIfNeeded()
        let fileURL = postFileURL(id: id)
        guard var post: PhotoPost = readJSON(at: fileURL) else {
            throw GalleryStoreError.postNotFound(id)
        }

        let validIDs = Set(loadDirectoryJSONs(in: itemsDirectory, as: FramedPhoto.self).map(\.id))
        let cleaned = deduplicated(photoIDs.filter { validIDs.contains($0) })
        let claimed = Set(cleaned)

        for var other in loadDirectoryJSONs(in: postsDirectory, as: PhotoPost.self) where other.id != id {
            let before = other.photoIDs.count
            other.photoIDs.removeAll { claimed.contains($0) }
            if other.photoIDs.count != before {
                if other.photoIDs.isEmpty {
                    Self.coordinatedRemove(at: postFileURL(id: other.id))
                } else {
                    other.updatedAt = normalizedNow()
                    try writeJSON(other, to: postFileURL(id: other.id))
                }
            }
        }

        post.photoIDs = cleaned
        post.updatedAt = normalizedNow()
        if post.photoIDs.isEmpty {
            Self.coordinatedRemove(at: fileURL)
        } else {
            try writeJSON(post, to: fileURL)
        }
        return post
    }

    public func ungroupPost(id: UUID) throws {
        try migrateLegacyCatalogIfNeeded()
        Self.coordinatedRemove(at: postFileURL(id: id))
    }

    public func deletePost(id: UUID) throws {
        try migrateLegacyCatalogIfNeeded()
        let fileURL = postFileURL(id: id)
        guard let post: PhotoPost = readJSON(at: fileURL) else { return }

        Self.coordinatedRemove(at: fileURL)

        for photoID in post.photoIDs {
            let itemURL = itemFileURL(id: photoID)
            if let existing: FramedPhoto = readJSON(at: itemURL) {
                Self.coordinatedRemove(at: itemURL)
                removeFiles(for: existing)
            }
        }
    }

    // MARK: - Published Instagram Posts Tracking

    public func loadPublishedPosts() throws -> [PublishedInstagramPost] {
        loadDirectoryJSONs(in: publishedDirectory, as: PublishedInstagramPost.self)
            .sorted { $0.publishedAt > $1.publishedAt }
    }

    public func savePublishedPost(_ post: PublishedInstagramPost) throws {
        try ensureDirectories()
        try writeJSON(post, to: publishedFileURL(id: post.id))
    }

    public func deletePublishedPost(id: String) throws {
        Self.coordinatedRemove(at: publishedFileURL(id: id))
    }

    // MARK: - Scheduled Instagram Posts

    public func loadScheduledPosts() throws -> [ScheduledInstagramPost] {
        loadDirectoryJSONs(in: scheduledDirectory, as: ScheduledInstagramPost.self)
            .sorted { $0.scheduledAt < $1.scheduledAt }
    }

    public func saveScheduledPost(_ post: ScheduledInstagramPost) throws {
        try ensureDirectories()
        try writeJSON(post, to: scheduledFileURL(id: post.id))
    }

    public func deleteScheduledPost(id: String) throws {
        Self.coordinatedRemove(at: scheduledFileURL(id: id))
    }

    // MARK: - Lossless Local -> Sync Folder Merge

    /// Copies items, posts, originals, and thumbnails from `source` that do not yet exist in this store.
    /// Returns the number of newly copied photos. Idempotent if called repeatedly.
    @discardableResult
    public func mergeFrom(source: GalleryStore) throws -> Int {
        guard source.rootURL.standardizedFileURL != rootURL.standardizedFileURL else {
            return 0
        }
        try ensureDirectories()
        try migrateLegacyCatalogIfNeeded()

        let sourceCatalog = try source.loadCatalog()
        let destinationCatalog = try loadCatalog()
        let existingItemIDs = Set(destinationCatalog.items.map(\.id))
        let existingPostIDs = Set(destinationCatalog.posts.map(\.id))

        var copiedItems = 0
        for item in sourceCatalog.items where !existingItemIDs.contains(item.id) {
            if let origData = try? source.originalData(for: item) {
                let destOrig = originalURL(for: item)
                if !FileManager.default.fileExists(atPath: destOrig.path) {
                    try Self.coordinatedWrite(data: origData, to: destOrig)
                }
            }
            if let thumbData = try? Self.coordinatedReadData(at: source.thumbnailURL(for: item)) {
                let destThumb = thumbnailURL(for: item)
                if !FileManager.default.fileExists(atPath: destThumb.path) {
                    try Self.coordinatedWrite(data: thumbData, to: destThumb)
                }
            }
            try writeJSON(item, to: itemFileURL(id: item.id))
            copiedItems += 1
        }

        for post in sourceCatalog.posts where !existingPostIDs.contains(post.id) {
            try writeJSON(post, to: postFileURL(id: post.id))
        }

        let sourcePublished = (try? source.loadPublishedPosts()) ?? []
        let destPublishedIDs = Set(((try? loadPublishedPosts()) ?? []).map(\.id))
        for published in sourcePublished where !destPublishedIDs.contains(published.id) {
            try writeJSON(published, to: publishedFileURL(id: published.id))
        }

        let sourceScheduled = (try? source.loadScheduledPosts()) ?? []
        let destScheduledIDs = Set(((try? loadScheduledPosts()) ?? []).map(\.id))
        for scheduled in sourceScheduled where !destScheduledIDs.contains(scheduled.id) {
            try writeJSON(scheduled, to: scheduledFileURL(id: scheduled.id))
        }

        return copiedItems
    }

    // MARK: - Coordinated & Ubiquitous-Aware File I/O

    public func originalData(for item: FramedPhoto) throws -> Data {
        try Self.coordinatedReadData(at: originalURL(for: item))
    }

    /// Reads file bytes through `NSFileCoordinator`, triggering an iCloud Drive download first if evicted.
    public static func coordinatedReadData(at url: URL) throws -> Data {
        triggerUbiquitousDownloadIfNeeded(at: url)

        var coordinatorError: NSError?
        var readResult: Result<Data, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { coordinatedURL in
            do {
                readResult = .success(try Data(contentsOf: coordinatedURL))
            } catch {
                readResult = .failure(error)
            }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        switch readResult {
        case .success(let data):
            return data
        case .failure(let error):
            throw error
        case .none:
            throw CocoaError(.fileReadUnknown)
        }
    }

    public static func coordinatedWrite(data: Data, to url: URL) throws {
        var coordinatorError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { coordinatedURL in
            do {
                try data.write(to: coordinatedURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordinatorError {
            throw coordinatorError
        }
        if let writeError {
            throw writeError
        }
    }

    private static func coordinatedRemove(at url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) || placeholderURLIfPresent(for: url) != nil else { return }
        var coordinatorError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &coordinatorError) { coordinatedURL in
            try? fm.removeItem(at: coordinatedURL)
        }
    }

    private static func triggerUbiquitousDownloadIfNeeded(at url: URL) {
        let fm = FileManager.default
        if let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus != .current {
            try? fm.startDownloadingUbiquitousItem(at: url)
        } else if !fm.fileExists(atPath: url.path), placeholderURLIfPresent(for: url) != nil {
            try? fm.startDownloadingUbiquitousItem(at: url)
        }
    }

    private static func placeholderURLIfPresent(for url: URL) -> URL? {
        let placeholder = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).icloud")
        return FileManager.default.fileExists(atPath: placeholder.path) ? placeholder : nil
    }

    private func placeholderURLIfPresent(for url: URL) -> URL? {
        Self.placeholderURLIfPresent(for: url)
    }

    // MARK: - Legacy Single-File Migration

    private func migrateLegacyCatalogIfNeeded() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyCatalogURL.path)
                || placeholderURLIfPresent(for: legacyCatalogURL) != nil else {
            return
        }

        let data = try Self.coordinatedReadData(at: legacyCatalogURL)
        let decoder = makeDecoder()
        let envelope = try decoder.decode(GalleryEnvelope.self, from: data)

        try ensureDirectories()

        for item in envelope.items {
            let dest = itemFileURL(id: item.id)
            if !fm.fileExists(atPath: dest.path) {
                try writeJSON(item, to: dest)
            }
        }

        for post in envelope.posts {
            let dest = postFileURL(id: post.id)
            if !fm.fileExists(atPath: dest.path) {
                try writeJSON(post, to: dest)
            }
        }

        // Preserve a backup copy of legacy gallery.json while preventing deleted items from re-migrating later
        var coordinatorError: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: legacyCatalogURL,
            options: .forMoving,
            writingItemAt: migratedCatalogBackupURL,
            options: .forReplacing,
            error: &coordinatorError
        ) { sourceURL, destURL in
            if fm.fileExists(atPath: destURL.path) {
                try? fm.removeItem(at: destURL)
            }
            try? fm.moveItem(at: sourceURL, to: destURL)
        }
    }

    // MARK: - Helpers

    private func loadDirectoryJSONs<T: Decodable>(in directory: URL, as type: T.Type) -> [T] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey],
            options: []
        ) else {
            return []
        }

        let decoder = makeDecoder()
        var results: [T] = []
        var seenFilenames = Set<String>()

        for entryURL in urls {
            let name = entryURL.lastPathComponent
            let resolvedURL: URL

            if name.hasPrefix(".") && name.hasSuffix(".json.icloud") {
                // Evicted iCloud Drive placeholder: strip leading "." and trailing ".icloud"
                let realName = String(name.dropFirst().dropLast(".icloud".count))
                resolvedURL = directory.appendingPathComponent(realName)
                Self.triggerUbiquitousDownloadIfNeeded(at: resolvedURL)
            } else if name.hasSuffix(".json") && !name.hasPrefix(".") {
                resolvedURL = entryURL
            } else {
                continue
            }

            guard seenFilenames.insert(resolvedURL.lastPathComponent).inserted else { continue }
            if let data = try? Self.coordinatedReadData(at: resolvedURL),
               let decoded = try? decoder.decode(T.self, from: data) {
                results.append(decoded)
            }
        }
        return results
    }

    private func readJSON<T: Decodable>(at url: URL) -> T? {
        guard let data = try? Self.coordinatedReadData(at: url) else { return nil }
        return try? makeDecoder().decode(T.self, from: data)
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try Self.coordinatedWrite(data: data, to: url)
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    private func normalizedNow() -> Date {
        Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
    }

    private func deduplicated(_ ids: [UUID]) -> [UUID] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func removeFiles(for item: FramedPhoto) {
        Self.coordinatedRemove(at: originalURL(for: item))
        Self.coordinatedRemove(at: thumbnailURL(for: item))
    }

    private func ensureDirectories() throws {
        let fm = FileManager.default
        for dir in [rootURL, itemsDirectory, postsDirectory, originalsDirectory, thumbnailsDirectory, publishedDirectory, scheduledDirectory] {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }
}

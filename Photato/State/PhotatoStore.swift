import CoreGraphics
import Foundation
import Observation
import PhotatoCore
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Background image decoding, EXIF parsing, and JPEG rendering worker off the main actor.
nonisolated enum PhotoWork {
    struct LoadedPhoto: Sendable {
        let originalData: Data
        let previewImage: CGImage
        let metadata: PhotoMetadata
        let aura: PhotoAuraPalette
    }

    @concurrent
    static func decode(data: Data) async -> LoadedPhoto? {
        guard let preview = ImageLoader.loadOrientedCGImage(from: data, maxPixelSize: 2048) else {
            return nil
        }
        let metadata = ExifReader.read(from: data)
        let aura = PhotoAuraPalette.extract(from: preview)
        return LoadedPhoto(originalData: data, previewImage: preview, metadata: metadata, aura: aura)
    }

    @concurrent
    static func loadAndDecode(url: URL) async -> LoadedPhoto? {
        guard let data = try? GalleryStore.coordinatedReadData(at: url) else {
            return nil
        }
        return await decode(data: data)
    }

    @concurrent
    static func renderThumbnail(
        previewImage: CGImage,
        metadata: PhotoMetadata,
        crop: CropState,
        mat: MatStyle
    ) async -> Data? {
        try? FrameRenderer.exportJPEG(
            image: previewImage,
            metadata: metadata,
            crop: crop,
            mat: mat,
            spec: ExportSpec(pixelWidth: 420, pixelHeight: 560, jpegQuality: 0.85)
        )
    }

    @concurrent
    static func renderThumbnail(
        originalData: Data,
        metadata: PhotoMetadata,
        crop: CropState,
        mat: MatStyle
    ) async -> Data? {
        guard let source = ImageLoader.loadOrientedCGImage(from: originalData, maxPixelSize: 1200) else {
            return nil
        }
        return try? FrameRenderer.exportJPEG(
            image: source,
            metadata: metadata,
            crop: crop,
            mat: mat,
            spec: ExportSpec(pixelWidth: 420, pixelHeight: 560, jpegQuality: 0.85)
        )
    }

    @concurrent
    static func renderExportJPEG(
        originalData: Data,
        metadata: PhotoMetadata,
        crop: CropState,
        mat: MatStyle
    ) async throws -> Data {
        guard let source = ImageLoader.loadOrientedCGImage(from: originalData, maxPixelSize: nil) else {
            throw FrameRendererError.imageCreationFailed
        }
        return try FrameRenderer.exportJPEG(
            image: source,
            metadata: metadata,
            crop: crop,
            mat: mat,
            spec: .instagramPortrait
        )
    }
}

/// Transferable JPEG document for native macOS/iPadOS/iOS file export.
struct ExportedJPEGDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.jpeg] }
    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Unified gallery entry representing either a user-named Post stack or an individual print.
enum GalleryEntry: Identifiable, Hashable {
    case post(PhotoPost, [FramedPhoto])
    case single(FramedPhoto)

    var id: UUID {
        switch self {
        case .post(let post, _): post.id
        case .single(let item): item.id
        }
    }

    var updatedAt: Date {
        switch self {
        case .post(let post, _): post.updatedAt
        case .single(let item): item.updatedAt
        }
    }
}

/// Main-actor UI state store for Photato (shared across iPhone, iPad, and Mac).
@Observable
final class PhotatoStore {
    private(set) var galleryStore: GalleryStore
    private let syncManager = SyncFolderManager()

    var items: [FramedPhoto] = []
    var posts: [PhotoPost] = []
    private(set) var galleryEntries: [GalleryEntry] = []

    private(set) var syncFolderName: String?
    private(set) var isSyncing = false
    private(set) var hasCompletedInitialLoad = false
    private(set) var lastSyncedAt: Date?

    var isSyncEnabled: Bool {
        syncFolderName != nil
    }

    var isInitialGalleryLoading: Bool {
        !hasCompletedInitialLoad && galleryEntries.isEmpty
    }

    private(set) var instagramAccount: InstagramCredentials?
    private(set) var b2Account: BackblazeB2Credentials?
    private(set) var schedulerAccount: SchedulerCredentials?
    private(set) var isPublishingToInstagram = false
    private(set) var publishStage: InstagramPublishStage?
    private(set) var isSchedulingPost = false
    private(set) var schedulerStage: SchedulerStage?

    private(set) var publishedPosts: [PublishedInstagramPost] = []
    private(set) var scheduledPosts: [ScheduledInstagramPost] = []
    private(set) var postedPhotoIDs: Set<UUID> = []
    private(set) var postedPostIDs: Set<UUID> = []
    private(set) var scheduledPhotoDates: [UUID: Date] = [:]
    private(set) var scheduledPostDates: [UUID: Date] = [:]
    private(set) var isRefreshingInsights = false
    private(set) var isSyncingSchedules = false
    var insightsError: String?

    var isInstagramReady: Bool {
        instagramAccount != nil && b2Account != nil
    }

    var isSchedulerReady: Bool {
        isInstagramReady && schedulerAccount != nil
    }

    var upcomingScheduledPosts: [ScheduledInstagramPost] {
        scheduledPosts.filter(\.isActiveQueueItem)
    }

    func scheduledDate(forPhotoID id: UUID) -> Date? {
        scheduledPhotoDates[id]
    }

    func scheduledDate(forPostID id: UUID) -> Date? {
        scheduledPostDates[id]
    }

    func isPosted(photoID: UUID) -> Bool {
        if let explicit = items.first(where: { $0.id == photoID })?.isPostedToInstagram {
            return explicit
        }
        return postedPhotoIDs.contains(photoID)
    }

    func isPosted(postID: UUID) -> Bool {
        if let explicit = posts.first(where: { $0.id == postID })?.isPostedToInstagram {
            return explicit
        }
        return postedPostIDs.contains(postID)
    }

    var isActivePosted: Bool {
        if let activePostID, isEditingPost {
            return isPosted(postID: activePostID)
        }
        if let activeItemID {
            return isPosted(photoID: activeItemID)
        }
        return false
    }

    func setActivePosted(_ posted: Bool) {
        if let activePostID, isEditingPost, let post = posts.first(where: { $0.id == activePostID }) {
            setPosted(posted, for: post)
            showStatus(posted ? "Marked post as Posted" : "Unmarked as Posted")
        } else if let activeItemID, let item = items.first(where: { $0.id == activeItemID }) {
            setPosted(posted, for: item)
            showStatus(posted ? "Marked photo as Posted" : "Unmarked as Posted")
        }
    }

    func setPosted(_ posted: Bool, for item: FramedPhoto) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isPostedToInstagram = posted
        let snapshot = items[idx]
        if !posted {
            postedPhotoIDs.remove(item.id)
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        enqueueDiskWrite {
            _ = try? storeRef.update(item: snapshot, thumbnailData: nil)
        }
    }

    func setPosted(_ posted: Bool, for post: PhotoPost) {
        guard let idx = posts.firstIndex(where: { $0.id == post.id }) else { return }
        posts[idx].isPostedToInstagram = posted
        if !posted {
            postedPostIDs.remove(post.id)
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let postID = post.id
        enqueueDiskWrite {
            _ = try? storeRef.setPostPosted(id: postID, isPosted: posted)
        }
    }

    func setEntriesPosted(_ posted: Bool, ids: [UUID]) {
        let idSet = Set(ids)
        var updatedItems: [FramedPhoto] = []
        var updatedPostIDs: [UUID] = []

        for idx in posts.indices where idSet.contains(posts[idx].id) {
            posts[idx].isPostedToInstagram = posted
            updatedPostIDs.append(posts[idx].id)
            if !posted {
                postedPostIDs.remove(posts[idx].id)
            }
        }
        for idx in items.indices where idSet.contains(items[idx].id) {
            items[idx].isPostedToInstagram = posted
            updatedItems.append(items[idx])
            if !posted {
                postedPhotoIDs.remove(items[idx].id)
            }
        }

        rebuildGalleryEntries()

        let storeRef = galleryStore
        let itemSnapshots = updatedItems
        let postIDs = updatedPostIDs
        enqueueDiskWrite {
            for postID in postIDs {
                _ = try? storeRef.setPostPosted(id: postID, isPosted: posted)
            }
            for item in itemSnapshots {
                _ = try? storeRef.update(item: item, thumbnailData: nil)
            }
        }

        let count = updatedPostIDs.count + updatedItems.count
        if count > 0 {
            showStatus(posted ? "Marked \(count) as Posted" : "Unmarked \(count) as Posted")
        }
    }

    var activeItemID: UUID?
    var activePostID: UUID?
    var activePostName: String = ""
    var activePostPhotoIDs: [UUID] = []
    var slideChangeToken: Int = 0

    var originalData: Data?
    var previewImage: CGImage?
    var activeAura: PhotoAuraPalette = .neutralWarm
    var metadata: PhotoMetadata = .empty
    var crop: CropState = .identity
    var mat: MatStyle = .white

    var isLoadingPhoto = false
    var isImportingBatch = false
    var importProgressMessage: String?
    var importProgressFraction: Double?
    var isExporting = false
    var statusMessage: String?
    var errorMessage: String?
    var shareFileURL: URL?

    private var isSuppressingAutoSave = false
    private var autoSaveTask: Task<Void, Never>?
    private var remoteRefreshTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var pendingDiskTask: Task<Void, Never>?

    init(galleryStore: GalleryStore? = nil) {
        self.instagramAccount = KeychainCredentialsStore.loadInstagram()
        self.b2Account = KeychainCredentialsStore.loadB2()
        self.schedulerAccount = KeychainCredentialsStore.loadScheduler()

        if let galleryStore {
            self.galleryStore = galleryStore
            reloadGallery()
            self.hasCompletedInitialLoad = true
        } else if let syncedURL = syncManager.restoreBookmarkedFolder() {
            self.galleryStore = GalleryStore(rootURL: syncedURL)
            self.syncFolderName = syncManager.folderName
            self.hasCompletedInitialLoad = false
            startWatchingSyncFolder()
            Task { [weak self] in
                await self?.syncNow()
            }
        } else {
            self.galleryStore = GalleryStore(rootURL: GalleryStore.defaultRootURL())
            reloadGallery()
            self.hasCompletedInitialLoad = true
        }
    }

    var hasPhoto: Bool {
        previewImage != nil && originalData != nil
    }

    var isEditingPost: Bool {
        activePostID != nil && !activePostPhotoIDs.isEmpty
    }

    var activePostItems: [FramedPhoto] {
        let lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return activePostPhotoIDs.compactMap { lookup[$0] }
    }

    var activeSlideIndex: Int {
        guard let activeItemID, let idx = activePostPhotoIDs.firstIndex(of: activeItemID) else {
            return 0
        }
        return idx
    }

    private func activeSlideDiffersFromSaved(id: UUID) -> Bool {
        guard let saved = items.first(where: { $0.id == id }) else { return false }
        return metadata != saved.metadata || cropsDiffer(crop.clamped(), saved.crop.clamped())
    }

    private func cropsDiffer(_ lhs: CropState, _ rhs: CropState) -> Bool {
        abs(lhs.zoom - rhs.zoom) > 1e-6
            || abs(lhs.panX - rhs.panX) > 1e-6
            || abs(lhs.panY - rhs.panY) > 1e-6
    }

    /// Rebuilds the cached gallery feed ordered by most recently updated, grouping post photos into stacked post cards.
    private func rebuildGalleryEntries() {
        let lookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var groupedIDs = Set<UUID>()
        var entries: [GalleryEntry] = []

        for post in posts {
            let photos = post.photoIDs.compactMap { lookup[$0] }
            guard !photos.isEmpty else { continue }
            groupedIDs.formUnion(photos.map(\.id))
            entries.append(.post(post, photos))
        }

        for item in items where !groupedIDs.contains(item.id) {
            entries.append(.single(item))
        }

        galleryEntries = entries.sorted { $0.updatedAt > $1.updatedAt }
    }

    var ungroupedItems: [FramedPhoto] {
        let groupedIDs = Set(posts.flatMap(\.photoIDs))
        return items.filter { !groupedIDs.contains($0.id) }
    }

    private func enqueueDiskWrite(_ work: @escaping @Sendable () -> Void) {
        let previous = pendingDiskTask
        pendingDiskTask = Task.detached(priority: .utility) {
            await previous?.value
            work()
        }
    }

    private func flushDiskWrites() async {
        await pendingDiskTask?.value
    }

    func reloadGallery() {
        let catalog = (try? galleryStore.loadCatalog()) ?? GalleryCatalog()
        let published = (try? galleryStore.loadPublishedPosts()) ?? []
        let scheduled = (try? galleryStore.loadScheduledPosts()) ?? []
        applyCatalog(catalog)
        applyPublishedPosts(published)
        applyScheduledPosts(scheduled)
    }

    private func applyCatalog(_ catalog: GalleryCatalog) {
        items = catalog.items
        posts = catalog.posts
        rebuildGalleryEntries()

        if let activePostID, let refreshed = posts.first(where: { $0.id == activePostID }) {
            activePostName = refreshed.name
            activePostPhotoIDs = refreshed.photoIDs
        }
    }

    private func applyPublishedPosts(_ records: [PublishedInstagramPost]) {
        publishedPosts = records.sorted { $0.publishedAt > $1.publishedAt }
        postedPhotoIDs = Set(publishedPosts.flatMap(\.sourcePhotoIDs))
        postedPostIDs = Set(publishedPosts.compactMap(\.sourcePostID))
    }

    private func applyScheduledPosts(_ records: [ScheduledInstagramPost]) {
        scheduledPosts = records.sorted { $0.scheduledAt < $1.scheduledAt }
        var photoMap: [UUID: Date] = [:]
        var postMap: [UUID: Date] = [:]
        for record in scheduledPosts where record.isActiveQueueItem {
            if let postID = record.sourcePostID {
                if let existing = postMap[postID] {
                    postMap[postID] = min(existing, record.scheduledAt)
                } else {
                    postMap[postID] = record.scheduledAt
                }
            }
            for photoID in record.sourcePhotoIDs {
                if let existing = photoMap[photoID] {
                    photoMap[photoID] = min(existing, record.scheduledAt)
                } else {
                    photoMap[photoID] = record.scheduledAt
                }
            }
        }
        scheduledPhotoDates = photoMap
        scheduledPostDates = postMap
    }

    // MARK: - iCloud Drive Folder Sync

    func connectSyncFolder(url: URL) async {
        flushAutoSave()
        await flushDiskWrites()

        isSyncing = true
        errorMessage = nil
        defer { isSyncing = false }

        do {
            let activeURL = try syncManager.connect(url: url)
            let localStore = GalleryStore(rootURL: GalleryStore.defaultRootURL())
            let cloudStore = GalleryStore(rootURL: activeURL)

            let (mergedCount, catalog, published, scheduled) = try await Task.detached(priority: .userInitiated) {
                let merged = try cloudStore.mergeFrom(source: localStore)
                let loaded = try cloudStore.loadCatalog()
                let loadedPublished = (try? cloudStore.loadPublishedPosts()) ?? []
                let loadedScheduled = (try? cloudStore.loadScheduledPosts()) ?? []
                return (merged, loaded, loadedPublished, loadedScheduled)
            }.value

            galleryStore = cloudStore
            syncFolderName = syncManager.folderName
            applyCatalog(catalog)
            applyPublishedPosts(published)
            applyScheduledPosts(scheduled)
            hasCompletedInitialLoad = true
            lastSyncedAt = Date()
            startWatchingSyncFolder()

            if mergedCount > 0 {
                let noun = mergedCount == 1 ? "photo" : "photos"
                showStatus("Synced \(mergedCount) local \(noun) to \(syncFolderName ?? "iCloud Drive")")
            } else {
                showStatus("Connected to \(syncFolderName ?? "iCloud Drive")")
            }
        } catch {
            errorMessage = "Could not connect that folder. Pick a folder inside iCloud Drive."
        }
    }

    func disconnectSyncFolder() async {
        flushAutoSave()
        await flushDiskWrites()
        remoteRefreshTask?.cancel()

        syncManager.disconnect()
        syncFolderName = nil
        lastSyncedAt = nil

        let localStore = GalleryStore(rootURL: GalleryStore.defaultRootURL())
        galleryStore = localStore

        let (catalog, published, scheduled) = await Task.detached(priority: .userInitiated) {
            let loaded = (try? localStore.loadCatalog()) ?? GalleryCatalog()
            let loadedPublished = (try? localStore.loadPublishedPosts()) ?? []
            let loadedScheduled = (try? localStore.loadScheduledPosts()) ?? []
            return (loaded, loadedPublished, loadedScheduled)
        }.value
        applyCatalog(catalog)
        applyPublishedPosts(published)
        applyScheduledPosts(scheduled)
        hasCompletedInitialLoad = true
        showStatus("Switched back to local gallery")
    }

    func syncNow() async {
        guard !isSyncing else { return }
        await flushDiskWrites()
        isSyncing = true
        defer {
            isSyncing = false
            hasCompletedInitialLoad = true
        }

        let storeRef = galleryStore
        let (catalog, published, scheduled) = await Task.detached(priority: .utility) {
            let loaded = (try? storeRef.loadCatalog()) ?? GalleryCatalog()
            let loadedPublished = (try? storeRef.loadPublishedPosts()) ?? []
            let loadedScheduled = (try? storeRef.loadScheduledPosts()) ?? []
            return (loaded, loadedPublished, loadedScheduled)
        }.value

        if catalog.items != items || catalog.posts != posts {
            applyCatalog(catalog)
        }
        if published != publishedPosts {
            applyPublishedPosts(published)
        }
        if scheduled != scheduledPosts {
            applyScheduledPosts(scheduled)
        }
        if isSyncEnabled {
            lastSyncedAt = Date()
        }
    }

    private func startWatchingSyncFolder() {
        syncManager.startWatching { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleRemoteRefresh()
            }
        }
    }

    private func scheduleRemoteRefresh() {
        remoteRefreshTask?.cancel()
        remoteRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await self?.syncNow()
        }
    }

    // MARK: - Single & Batch Import

    func importPhoto(data: Data) async {
        flushAutoSave()
        isLoadingPhoto = true
        errorMessage = nil
        defer { isLoadingPhoto = false }

        guard let loaded = await PhotoWork.decode(data: data) else {
            errorMessage = "Could not read that image. Try a JPEG, HEIC, PNG, or RAW photo."
            return
        }

        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        let newItem = FramedPhoto(
            createdAt: now,
            updatedAt: now,
            metadata: loaded.metadata,
            crop: .identity,
            mat: .white
        )

        isSuppressingAutoSave = true
        activePostID = nil
        activePostName = ""
        activePostPhotoIDs = []
        activeItemID = newItem.id
        originalData = loaded.originalData
        previewImage = loaded.previewImage
        activeAura = loaded.aura
        metadata = loaded.metadata
        crop = .identity
        mat = .white
        shareFileURL = nil
        isSuppressingAutoSave = false

        items.insert(newItem, at: 0)
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let preview = loaded.previewImage
        let original = loaded.originalData
        let meta = loaded.metadata
        let initialCacheKey = "\(newItem.id.uuidString)-\(newItem.updatedAt.timeIntervalSince1970)"
        enqueueDiskWrite {
            let thumb = try? FrameRenderer.exportJPEG(
                image: preview,
                metadata: meta,
                crop: .identity,
                mat: .white,
                spec: ExportSpec(pixelWidth: 420, pixelHeight: 560, jpegQuality: 0.85)
            )
            if let saved = try? storeRef.save(originalData: original, item: newItem, thumbnailData: thumb),
               let thumb {
                ThumbnailCache.shared.store(thumbnailData: thumb, forKey: initialCacheKey)
                let savedKey = "\(saved.id.uuidString)-\(saved.updatedAt.timeIntervalSince1970)"
                if savedKey != initialCacheKey {
                    ThumbnailCache.shared.store(thumbnailData: thumb, forKey: savedKey)
                }
            }
        }
    }

    func importPhoto(from url: URL) async {
        guard let data = readSecurityScopedData(from: url) else {
            errorMessage = "Unable to open the selected file."
            return
        }
        await importPhoto(data: data)
    }

    func updateImportProgress(completed: Int, total: Int, verb: String) {
        isImportingBatch = true
        if total <= 1 {
            importProgressMessage = "\(verb) photo…"
            importProgressFraction = nil
        } else {
            let shown = min(completed + 1, total)
            importProgressMessage = "\(verb) \(shown) of \(total) photos…"
            importProgressFraction = Double(completed) / Double(total)
        }
    }

    func finishImportProgress() {
        isImportingBatch = false
        importProgressMessage = nil
        importProgressFraction = nil
    }

    /// Imports multiple photos at once, saves each with EXIF + white-mat thumbnail, groups them into a named Post, and opens it.
    @discardableResult
    func importBatchIntoNewPost(dataList: [Data], name: String) async -> PhotoPost? {
        guard !dataList.isEmpty else { return nil }
        isLoadingPhoto = true
        errorMessage = nil
        updateImportProgress(completed: 0, total: dataList.count, verb: "Framing")
        defer {
            finishImportProgress()
            isLoadingPhoto = false
        }

        await flushDiskWrites()

        var savedIDs: [UUID] = []
        for (idx, data) in dataList.enumerated() {
            updateImportProgress(completed: idx, total: dataList.count, verb: "Framing")
            guard let loaded = await PhotoWork.decode(data: data) else { continue }
            let thumb = await PhotoWork.renderThumbnail(
                previewImage: loaded.previewImage,
                metadata: loaded.metadata,
                crop: .identity,
                mat: .white
            )
            let newItem = FramedPhoto(metadata: loaded.metadata, crop: .identity, mat: .white)
            if let saved = try? galleryStore.save(originalData: loaded.originalData, item: newItem, thumbnailData: thumb) {
                savedIDs.append(saved.id)
            }
        }

        guard !savedIDs.isEmpty else {
            errorMessage = "Could not read the selected photographs."
            return nil
        }

        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Untitled Post"
            : name.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let post = try galleryStore.createPost(name: resolvedName, photoIDs: savedIDs)
            reloadGallery()
            await openPost(post)
            return post
        } catch {
            errorMessage = "Could not create post group."
            return nil
        }
    }

    func appendPhotosToActivePost(dataList: [Data]) async {
        guard let postID = activePostID, !dataList.isEmpty else { return }
        flushAutoSave()
        errorMessage = nil
        updateImportProgress(completed: 0, total: dataList.count, verb: "Adding")
        defer { finishImportProgress() }

        await flushDiskWrites()

        var addedIDs: [UUID] = []
        for (idx, data) in dataList.enumerated() {
            updateImportProgress(completed: idx, total: dataList.count, verb: "Adding")
            guard let loaded = await PhotoWork.decode(data: data) else { continue }
            let thumb = await PhotoWork.renderThumbnail(
                previewImage: loaded.previewImage,
                metadata: loaded.metadata,
                crop: .identity,
                mat: .white
            )
            let newItem = FramedPhoto(metadata: loaded.metadata, crop: .identity, mat: .white)
            if let saved = try? galleryStore.save(originalData: loaded.originalData, item: newItem, thumbnailData: thumb) {
                addedIDs.append(saved.id)
            }
        }

        guard !addedIDs.isEmpty else { return }
        let merged = activePostPhotoIDs + addedIDs
        if let updated = try? galleryStore.updatePostPhotos(id: postID, photoIDs: merged) {
            reloadGallery()
            activePostPhotoIDs = updated.photoIDs
            if let firstAdded = addedIDs.first {
                await loadSlideItem(id: firstAdded)
            }
            showStatus(addedIDs.count == 1 ? "Added 1 photo to post" : "Added \(addedIDs.count) photos to post")
        }
    }

    func readDataFromURLs(_ urls: [URL]) -> [Data] {
        urls.compactMap { readSecurityScopedData(from: $0) }
    }

    func loadSample(_ sample: SamplePhotoGenerator.Sample) async {
        guard let data = SamplePhotoGenerator.makeJPEG(sample: sample) else { return }
        await importPhoto(data: data)
    }

    // MARK: - Opening & Navigating Saved Prints & Posts

    func openSavedItem(_ item: FramedPhoto) async {
        flushAutoSave()
        activePostID = nil
        activePostName = ""
        activePostPhotoIDs = []
        await loadSlideItem(id: item.id)
    }

    func openPost(_ post: PhotoPost) async {
        flushAutoSave()
        activePostID = post.id
        activePostName = post.name
        activePostPhotoIDs = post.photoIDs
        if let firstID = post.photoIDs.first {
            await loadSlideItem(id: firstID)
        }
    }

    func switchSlide(to itemID: UUID) async {
        guard itemID != activeItemID else { return }
        flushAutoSave()
        await loadSlideItem(id: itemID, animateSlide: true)
    }

    /// Debounces silent auto-save when the user pans, zooms, or edits EXIF so gestures never stall.
    func scheduleAutoSave() {
        guard !isSuppressingAutoSave, let activeItemID, activeSlideDiffersFromSaved(id: activeItemID) else {
            return
        }
        autoSaveTask?.cancel()
        autoSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            persistActiveSlideIfDirty()
        }
    }

    /// Immediately commits any pending edit to memory and dispatches thumbnail + disk persistence off the main actor.
    func flushAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        persistActiveSlideIfDirty()
    }

    private func persistActiveSlideIfDirty() {
        guard let activeItemID,
              activeSlideDiffersFromSaved(id: activeItemID),
              let idx = items.firstIndex(where: { $0.id == activeItemID }) else {
            return
        }

        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        var updatedItem = items[idx]
        let clampedCrop = crop.clamped()
        updatedItem.metadata = metadata
        updatedItem.crop = clampedCrop
        updatedItem.mat = .white
        updatedItem.updatedAt = now
        items[idx] = updatedItem
        items.sort { $0.updatedAt > $1.updatedAt }

        if let postIdx = posts.firstIndex(where: { $0.photoIDs.contains(activeItemID) }) {
            posts[postIdx].updatedAt = now
            posts.sort { $0.updatedAt > $1.updatedAt }
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let preview = previewImage
        let original = originalData
        let snapshot = updatedItem
        let optimisticKey = "\(snapshot.id.uuidString)-\(snapshot.updatedAt.timeIntervalSince1970)"
        enqueueDiskWrite {
            let thumb: Data?
            if let preview {
                thumb = try? FrameRenderer.exportJPEG(
                    image: preview,
                    metadata: snapshot.metadata,
                    crop: snapshot.crop,
                    mat: .white,
                    spec: ExportSpec(pixelWidth: 420, pixelHeight: 560, jpegQuality: 0.85)
                )
            } else if let original,
                      let source = ImageLoader.loadOrientedCGImage(from: original, maxPixelSize: 1200) {
                thumb = try? FrameRenderer.exportJPEG(
                    image: source,
                    metadata: snapshot.metadata,
                    crop: snapshot.crop,
                    mat: .white,
                    spec: ExportSpec(pixelWidth: 420, pixelHeight: 560, jpegQuality: 0.85)
                )
            } else {
                thumb = nil
            }

            if let persisted = try? storeRef.update(item: snapshot, thumbnailData: thumb),
               let thumb {
                ThumbnailCache.shared.store(thumbnailData: thumb, forKey: optimisticKey)
                let persistedKey = "\(persisted.id.uuidString)-\(persisted.updatedAt.timeIntervalSince1970)"
                if persistedKey != optimisticKey {
                    ThumbnailCache.shared.store(thumbnailData: thumb, forKey: persistedKey)
                }
            }
        }
    }

    private func loadSlideItem(id: UUID, animateSlide: Bool = false) async {
        await flushDiskWrites()
        guard let item = items.first(where: { $0.id == id }) else { return }
        isLoadingPhoto = true
        errorMessage = nil
        defer { isLoadingPhoto = false }

        let url = galleryStore.originalURL(for: item)
        guard let loaded = await PhotoWork.loadAndDecode(url: url) else {
            errorMessage = "Saved photo file could not be read."
            return
        }

        // Re-fetch latest in-memory metadata/crop in case an auto-save updated it while decoding
        let latest = items.first(where: { $0.id == id }) ?? item
        isSuppressingAutoSave = true
        activeItemID = latest.id
        originalData = loaded.originalData
        previewImage = loaded.previewImage
        activeAura = loaded.aura
        metadata = latest.metadata
        crop = latest.crop
        mat = .white
        shareFileURL = nil
        isSuppressingAutoSave = false
        if animateSlide {
            slideChangeToken += 1
        }
    }

    // MARK: - Post Management

    @discardableResult
    func createPostFromSelection(name: String, photoIDs: [UUID]) -> PhotoPost? {
        guard !photoIDs.isEmpty else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "Untitled Post" : trimmed

        let validIDs = Set(items.map(\.id))
        var seen = Set<UUID>()
        let deduped = photoIDs.filter { validIDs.contains($0) && seen.insert($0).inserted }
        guard !deduped.isEmpty else { return nil }

        // Optimistic in-memory update so grid reflows at 120fps without waiting on disk
        let claimed = Set(deduped)
        for idx in posts.indices {
            posts[idx].photoIDs.removeAll { claimed.contains($0) }
        }
        posts.removeAll { $0.photoIDs.isEmpty }
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
        let optimisticPost = PhotoPost(name: resolvedName, createdAt: now, updatedAt: now, photoIDs: deduped)
        posts.insert(optimisticPost, at: 0)
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let postID = optimisticPost.id
        enqueueDiskWrite {
            _ = try? storeRef.createPost(id: postID, name: resolvedName, photoIDs: deduped)
        }

        return optimisticPost
    }

    func renamePost(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let idx = posts.firstIndex(where: { $0.id == id }) {
            posts[idx].name = trimmed
            posts[idx].updatedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded())
            posts.sort { $0.updatedAt > $1.updatedAt }
            rebuildGalleryEntries()
        }
        if activePostID == id {
            activePostName = trimmed
        }

        let storeRef = galleryStore
        enqueueDiskWrite {
            _ = try? storeRef.renamePost(id: id, name: trimmed)
        }
    }

    func moveSlideInActivePost(id: UUID, offset: Int) {
        guard let postID = activePostID,
              let fromIdx = activePostPhotoIDs.firstIndex(of: id) else { return }
        let toIdx = fromIdx + offset
        guard activePostPhotoIDs.indices.contains(toIdx) else { return }
        var reordered = activePostPhotoIDs
        let moved = reordered.remove(at: fromIdx)
        reordered.insert(moved, at: toIdx)

        activePostPhotoIDs = reordered
        if let idx = posts.firstIndex(where: { $0.id == postID }) {
            posts[idx].photoIDs = reordered
            rebuildGalleryEntries()
        }

        let storeRef = galleryStore
        let reorderedIDs = reordered
        enqueueDiskWrite {
            _ = try? storeRef.updatePostPhotos(id: postID, photoIDs: reorderedIDs)
        }
    }

    func removeSlideFromActivePost(id: UUID) async {
        guard let postID = activePostID else { return }
        if activeItemID != id {
            flushAutoSave()
        } else {
            autoSaveTask?.cancel()
            autoSaveTask = nil
        }
        var remaining = activePostPhotoIDs
        remaining.removeAll { $0 == id }
        let storeRef = galleryStore

        if remaining.isEmpty {
            posts.removeAll { $0.id == postID }
            activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
            rebuildGalleryEntries()
            enqueueDiskWrite {
                try? storeRef.ungroupPost(id: postID)
            }
            return
        }

        activePostPhotoIDs = remaining
        if let idx = posts.firstIndex(where: { $0.id == postID }) {
            posts[idx].photoIDs = remaining
        }
        rebuildGalleryEntries()
        let remainingIDs = remaining
        enqueueDiskWrite {
            _ = try? storeRef.updatePostPhotos(id: postID, photoIDs: remainingIDs)
        }

        if activeItemID == id, let nextID = remaining.first {
            await loadSlideItem(id: nextID)
        }
    }

    func ungroupPost(_ post: PhotoPost) {
        posts.removeAll { $0.id == post.id }
        if activePostID == post.id {
            activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let postID = post.id
        enqueueDiskWrite {
            try? storeRef.ungroupPost(id: postID)
        }
    }

    func deletePost(_ post: PhotoPost) {
        let photoIDSet = Set(post.photoIDs)
        posts.removeAll { $0.id == post.id }
        items.removeAll { photoIDSet.contains($0.id) }
        if activePostID == post.id {
            autoSaveTask?.cancel()
            activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
            activeItemID = nil
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let postID = post.id
        enqueueDiskWrite {
            try? storeRef.deletePost(id: postID)
        }
    }

    func deleteItem(_ item: FramedPhoto) {
        items.removeAll { $0.id == item.id }
        for idx in posts.indices {
            posts[idx].photoIDs.removeAll { $0 == item.id }
        }
        posts.removeAll { $0.photoIDs.isEmpty }
        if activeItemID == item.id {
            autoSaveTask?.cancel()
            activeItemID = nil
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        let itemID = item.id
        enqueueDiskWrite {
            try? storeRef.delete(id: itemID)
        }
    }

    func deleteEntries(ids: [UUID]) {
        let idSet = Set(ids)
        let matchingPostIDs = posts.filter { idSet.contains($0.id) }.map(\.id)
        let postPhotoIDs = Set(posts.filter { idSet.contains($0.id) }.flatMap(\.photoIDs))
        let matchingItemIDs = items.filter { idSet.contains($0.id) && !postPhotoIDs.contains($0.id) }.map(\.id)

        posts.removeAll { idSet.contains($0.id) }
        items.removeAll { idSet.contains($0.id) || postPhotoIDs.contains($0.id) }
        for idx in posts.indices {
            posts[idx].photoIDs.removeAll { idSet.contains($0) || postPhotoIDs.contains($0) }
        }
        posts.removeAll { $0.photoIDs.isEmpty }

        if let activePostID, idSet.contains(activePostID) {
            autoSaveTask?.cancel()
            self.activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
            activeItemID = nil
        }
        if let activeItemID, idSet.contains(activeItemID) || postPhotoIDs.contains(activeItemID) {
            autoSaveTask?.cancel()
            self.activeItemID = nil
        }
        rebuildGalleryEntries()

        let storeRef = galleryStore
        enqueueDiskWrite {
            for postID in matchingPostIDs {
                try? storeRef.deletePost(id: postID)
            }
            for itemID in matchingItemIDs {
                try? storeRef.delete(id: itemID)
            }
        }
    }

    /// Expands a selection of gallery entry IDs (single prints and/or posts) into an ordered list of photo IDs.
    func expandedPhotoIDs(forEntryIDs entryIDs: [UUID]) -> [UUID] {
        var result: [UUID] = []
        var seen = Set<UUID>()
        for id in entryIDs {
            if let post = posts.first(where: { $0.id == id }) {
                for photoID in post.photoIDs where seen.insert(photoID).inserted {
                    result.append(photoID)
                }
            } else if items.contains(where: { $0.id == id }), seen.insert(id).inserted {
                result.append(id)
            }
        }
        return result
    }

    // MARK: - Instagram Direct Publishing (graph.instagram.com + Backblaze B2 Staging)

    @discardableResult
    func verifyAndSaveInstagram(accessToken: String, accountIDOverride: String? = nil) async throws -> InstagramCredentials {
        let publisher = InstagramPublisher()
        let profile = try await publisher.fetchProfile(
            accessToken: accessToken,
            accountIDOverride: accountIDOverride
        )
        let credentials = InstagramCredentials(
            accessToken: accessToken.trimmingCharacters(in: .whitespacesAndNewlines),
            userID: profile.userID,
            username: profile.username,
            refreshedAt: Date(),
            apiBackend: profile.apiBackend
        )
        KeychainCredentialsStore.saveInstagram(credentials)
        instagramAccount = credentials
        return credentials
    }

    func refreshInstagramTokenIfNeeded(force: Bool = false) async throws {
        guard var current = instagramAccount else { return }
        guard force || current.needsRefresh else { return }
        let publisher = InstagramPublisher()
        let refreshed = try await publisher.refreshLongLivedToken(current.accessToken)
        current.accessToken = refreshed.accessToken
        current.refreshedAt = Date()
        KeychainCredentialsStore.saveInstagram(current)
        instagramAccount = current
    }

    func disconnectInstagram() {
        KeychainCredentialsStore.deleteInstagram()
        instagramAccount = nil
    }

    @discardableResult
    func verifyAndSaveB2(keyID: String, applicationKey: String, bucketName: String?) async throws -> BackblazeB2Credentials {
        let client = BackblazeB2Client()
        let session = try await client.authorize(
            keyID: keyID,
            applicationKey: applicationKey,
            bucketNameOverride: bucketName
        )
        let credentials = BackblazeB2Credentials(
            keyID: keyID.trimmingCharacters(in: .whitespacesAndNewlines),
            applicationKey: applicationKey.trimmingCharacters(in: .whitespacesAndNewlines),
            bucketID: session.bucketID,
            bucketName: session.bucketName
        )
        KeychainCredentialsStore.saveB2(credentials)
        b2Account = credentials
        return credentials
    }

    func disconnectB2() {
        KeychainCredentialsStore.deleteB2()
        b2Account = nil
    }

    // MARK: - Cloudflare Worker Cloud Scheduler

    @discardableResult
    func verifyAndSaveScheduler(workerURL: String, apiKey: String) async throws -> SchedulerHealthStatus {
        let credentials = SchedulerCredentials(workerURL: workerURL, apiKey: apiKey)
        let client = CloudflareSchedulerClient()
        let health = try await client.verifyHealth(credentials: credentials)
        guard health.ok else {
            throw SchedulerError.serverError("Worker health check returned not ok.")
        }
        KeychainCredentialsStore.saveScheduler(credentials)
        schedulerAccount = credentials
        await refreshScheduledPosts()
        return health
    }

    func disconnectScheduler() {
        KeychainCredentialsStore.deleteScheduler()
        schedulerAccount = nil
    }

    func scheduleActivePost(
        scheduledAt: Date,
        caption: String,
        includeAllPostSlides: Bool
    ) async -> Result<ScheduledInstagramPost, Error> {
        guard !isSchedulingPost && !isPublishingToInstagram else {
            return .failure(SchedulerError.invalidResponse("Another publish or schedule operation is in progress."))
        }
        guard let b2 = b2Account else {
            return .failure(InstagramPublishError.invalidCredentials("Connect Backblaze B2 first."))
        }
        guard let ig = instagramAccount else {
            return .failure(InstagramPublishError.invalidCredentials("Connect your Instagram account first."))
        }
        guard let scheduler = schedulerAccount else {
            return .failure(SchedulerError.invalidConfiguration("Connect your Cloudflare Worker scheduler in Settings first."))
        }

        isSchedulingPost = true
        schedulerStage = .preparing
        defer {
            isSchedulingPost = false
            schedulerStage = nil
        }

        let jpegs: [Data]
        let sourcePostID: UUID?
        let sourcePhotoIDs: [UUID]
        if includeAllPostSlides && isEditingPost && activePostItems.count > 1 {
            jpegs = await renderActivePostJPEGs()
            sourcePostID = activePostID
            sourcePhotoIDs = activePostPhotoIDs
        } else if let single = await prepareExportJPEG() {
            jpegs = [single]
            sourcePostID = nil
            sourcePhotoIDs = activeItemID.map { [$0] } ?? []
        } else {
            jpegs = []
            sourcePostID = nil
            sourcePhotoIDs = []
        }

        guard !jpegs.isEmpty else {
            return .failure(InstagramPublishError.noPhotos)
        }

        let client = CloudflareSchedulerClient()
        do {
            let record = try await client.schedulePost(
                jpegs: jpegs,
                scheduledAt: scheduledAt,
                caption: caption,
                username: ig.username,
                sourcePostID: sourcePostID,
                sourcePhotoIDs: sourcePhotoIDs,
                b2: b2,
                scheduler: scheduler
            ) { stage in
                Task { @MainActor [weak self] in
                    self?.schedulerStage = stage
                }
            }

            var updated = scheduledPosts.filter { $0.id != record.id }
            updated.append(record)
            applyScheduledPosts(updated)

            let storeRef = galleryStore
            enqueueDiskWrite {
                try? storeRef.saveScheduledPost(record)
            }

            showStatus("Scheduled for \(record.scheduledAt.formatted(date: .abbreviated, time: .shortened))")
            return .success(record)
        } catch {
            return .failure(error)
        }
    }

    /// Reconciles remote Cloudflare Worker schedules with local iCloud Drive state,
    /// promoting any newly-published posts into `publishedPosts` + setting `isPostedToInstagram`.
    func refreshScheduledPosts() async {
        guard let scheduler = schedulerAccount, !isSyncingSchedules else { return }
        isSyncingSchedules = true
        defer { isSyncingSchedules = false }

        let client = CloudflareSchedulerClient()
        guard let remote = try? await client.listSchedules(credentials: scheduler) else { return }

        var activeQueue: [ScheduledInstagramPost] = []
        var promoted: [PublishedInstagramPost] = []
        var idsToDeleteFromLocalScheduled: [String] = []
        var promotedPostIDs: [UUID] = []
        var promotedSinglePhotoIDs: [UUID] = []

        for item in remote {
            if item.status == .published, let mediaID = item.publishedMediaID, !mediaID.isEmpty {
                idsToDeleteFromLocalScheduled.append(item.id)
                if !publishedPosts.contains(where: { $0.id == mediaID }) {
                    let published = PublishedInstagramPost(
                        id: mediaID,
                        username: item.username,
                        caption: item.caption,
                        mediaType: item.mediaType,
                        permalink: item.permalink,
                        remoteImageURL: item.remoteImageURL,
                        publishedAt: item.publishedAt ?? item.scheduledAt,
                        publishedFromPhotato: true,
                        sourcePostID: item.sourcePostID,
                        sourcePhotoIDs: item.sourcePhotoIDs,
                        insights: nil
                    )
                    promoted.append(published)
                }
                if let postID = item.sourcePostID {
                    promotedPostIDs.append(postID)
                } else if let photoID = item.sourcePhotoIDs.first {
                    promotedSinglePhotoIDs.append(photoID)
                }
            } else {
                activeQueue.append(item)
            }
        }

        // Remove any local scheduled records that were deleted/cancelled on another device
        let remoteIDs = Set(remote.map(\.id))
        for local in scheduledPosts where !remoteIDs.contains(local.id) {
            idsToDeleteFromLocalScheduled.append(local.id)
        }

        applyScheduledPosts(activeQueue)

        if !promoted.isEmpty {
            var mergedPublished = publishedPosts
            for rec in promoted {
                mergedPublished.removeAll { $0.id == rec.id }
                mergedPublished.insert(rec, at: 0)
            }
            applyPublishedPosts(mergedPublished)
        }

        var modifiedCatalog = false
        for postID in promotedPostIDs {
            if let idx = posts.firstIndex(where: { $0.id == postID }), posts[idx].isPostedToInstagram != true {
                posts[idx].isPostedToInstagram = true
                modifiedCatalog = true
            }
        }
        var updatedSingleSnapshots: [FramedPhoto] = []
        for photoID in promotedSinglePhotoIDs {
            if let idx = items.firstIndex(where: { $0.id == photoID }), items[idx].isPostedToInstagram != true {
                items[idx].isPostedToInstagram = true
                updatedSingleSnapshots.append(items[idx])
                modifiedCatalog = true
            }
        }
        if modifiedCatalog {
            rebuildGalleryEntries()
        }

        let storeRef = galleryStore
        let toSaveScheduled = activeQueue
        let toSavePublished = promoted
        let toDeleteScheduled = idsToDeleteFromLocalScheduled
        let toMarkPosts = promotedPostIDs
        let toUpdatePhotos = updatedSingleSnapshots
        enqueueDiskWrite {
            for s in toSaveScheduled {
                try? storeRef.saveScheduledPost(s)
            }
            for id in toDeleteScheduled {
                try? storeRef.deleteScheduledPost(id: id)
            }
            for p in toSavePublished {
                try? storeRef.savePublishedPost(p)
            }
            for postID in toMarkPosts {
                _ = try? storeRef.setPostPosted(id: postID, isPosted: true)
            }
            for photo in toUpdatePhotos {
                _ = try? storeRef.update(item: photo, thumbnailData: nil)
            }
        }
    }

    @discardableResult
    func updateScheduledPost(id: String, scheduledAt: Date, caption: String) async throws -> ScheduledInstagramPost {
        guard let scheduler = schedulerAccount else {
            throw SchedulerError.invalidConfiguration("Connect your Cloudflare Worker scheduler first.")
        }
        let client = CloudflareSchedulerClient()
        let updated = try await client.updateSchedule(
            id: id,
            scheduledAt: scheduledAt,
            caption: caption,
            credentials: scheduler
        )
        var list = scheduledPosts.filter { $0.id != updated.id }
        list.append(updated)
        applyScheduledPosts(list)

        let storeRef = galleryStore
        enqueueDiskWrite {
            try? storeRef.saveScheduledPost(updated)
        }
        showStatus("Updated schedule to \(updated.scheduledAt.formatted(date: .abbreviated, time: .shortened))")
        return updated
    }

    @discardableResult
    func publishScheduledPostNow(id: String) async throws -> ScheduledInstagramPost {
        guard let scheduler = schedulerAccount else {
            throw SchedulerError.invalidConfiguration("Connect your Cloudflare Worker scheduler first.")
        }
        let client = CloudflareSchedulerClient()
        let result = try await client.publishNow(id: id, credentials: scheduler)
        await refreshScheduledPosts()
        if result.status == .published {
            showStatus("Published to @\(result.username)")
        }
        return result
    }

    func cancelScheduledPost(id: String) async throws {
        guard let scheduler = schedulerAccount else {
            throw SchedulerError.invalidConfiguration("Connect your Cloudflare Worker scheduler first.")
        }
        let client = CloudflareSchedulerClient()
        try await client.cancelSchedule(id: id, credentials: scheduler)

        let remaining = scheduledPosts.filter { $0.id != id }
        applyScheduledPosts(remaining)

        let storeRef = galleryStore
        enqueueDiskWrite {
            try? storeRef.deleteScheduledPost(id: id)
        }
        showStatus("Cancelled scheduled post")
    }

    func publishActiveToInstagram(caption: String, includeAllPostSlides: Bool) async -> Result<String, Error> {
        guard !isPublishingToInstagram else {
            return .failure(InstagramPublishError.invalidResponse("A publish is already in progress."))
        }
        guard let b2 = b2Account else {
            return .failure(InstagramPublishError.invalidCredentials("Connect Backblaze B2 first."))
        }
        guard instagramAccount != nil else {
            return .failure(InstagramPublishError.invalidCredentials("Connect your Instagram account first."))
        }

        isPublishingToInstagram = true
        publishStage = .preparing
        defer {
            isPublishingToInstagram = false
            publishStage = nil
        }

        // Best-effort silent refresh if token is older than 25 days
        try? await refreshInstagramTokenIfNeeded(force: false)
        guard let ig = instagramAccount else {
            return .failure(InstagramPublishError.invalidCredentials("Instagram account disconnected."))
        }

        let jpegs: [Data]
        let sourcePostID: UUID?
        let sourcePhotoIDs: [UUID]
        if includeAllPostSlides && isEditingPost && activePostItems.count > 1 {
            jpegs = await renderActivePostJPEGs()
            sourcePostID = activePostID
            sourcePhotoIDs = activePostPhotoIDs
        } else if let single = await prepareExportJPEG() {
            jpegs = [single]
            sourcePostID = nil
            sourcePhotoIDs = activeItemID.map { [$0] } ?? []
        } else {
            jpegs = []
            sourcePostID = nil
            sourcePhotoIDs = []
        }

        guard !jpegs.isEmpty else {
            return .failure(InstagramPublishError.noPhotos)
        }

        let publisher = InstagramPublisher()
        do {
            let mediaID = try await publisher.publish(
                jpegs: jpegs,
                caption: caption,
                instagram: ig,
                b2: b2
            ) { stage in
                Task { @MainActor [weak self] in
                    self?.publishStage = stage
                }
            }

            // Record published post for Insights tracking + Posted badge (best-effort permalink lookup)
            let remoteDetails = try? await publisher.fetchMediaDetails(mediaID: mediaID, credentials: ig)
            let record = PublishedInstagramPost(
                id: mediaID,
                username: ig.username,
                caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                mediaType: jpegs.count > 1 ? "CAROUSEL_ALBUM" : "IMAGE",
                permalink: remoteDetails?.permalink,
                remoteImageURL: remoteDetails?.mediaURL,
                publishedAt: remoteDetails?.timestamp ?? Date(),
                publishedFromPhotato: true,
                sourcePostID: sourcePostID,
                sourcePhotoIDs: sourcePhotoIDs,
                insights: nil
            )
            var updatedList = publishedPosts.filter { $0.id != record.id }
            updatedList.insert(record, at: 0)
            applyPublishedPosts(updatedList)

            if let sourcePostID, let postIdx = posts.firstIndex(where: { $0.id == sourcePostID }) {
                posts[postIdx].isPostedToInstagram = true
                rebuildGalleryEntries()
            } else if let firstPhotoID = sourcePhotoIDs.first,
                      let itemIdx = items.firstIndex(where: { $0.id == firstPhotoID }) {
                items[itemIdx].isPostedToInstagram = true
                rebuildGalleryEntries()
            }

            let storeRef = galleryStore
            let updatedItemSnapshot = sourcePostID == nil
                ? sourcePhotoIDs.first.flatMap { id in items.first(where: { $0.id == id }) }
                : nil
            enqueueDiskWrite {
                try? storeRef.savePublishedPost(record)
                if let sourcePostID {
                    _ = try? storeRef.setPostPosted(id: sourcePostID, isPosted: true)
                } else if let updatedItemSnapshot {
                    _ = try? storeRef.update(item: updatedItemSnapshot, thumbnailData: nil)
                }
            }

            let message = jpegs.count > 1
                ? "Posted \(jpegs.count)-photo carousel to @\(ig.username)"
                : "Posted to @\(ig.username)"
            showStatus(message)
            return .success(mediaID)
        } catch {
            return .failure(error)
        }
    }

    /// Pulls live insights (and optionally imports recent posts from `@username`) from Instagram Graph API.
    func refreshInsights(importFromInstagram: Bool = false) async {
        guard !isRefreshingInsights else { return }
        guard instagramAccount != nil else {
            insightsError = "Connect your Instagram account to view insights."
            return
        }

        isRefreshingInsights = true
        insightsError = nil
        defer { isRefreshingInsights = false }

        await refreshScheduledPosts()
        try? await refreshInstagramTokenIfNeeded(force: false)
        guard let ig = instagramAccount else { return }

        let publisher = InstagramPublisher()
        var mergedByID = Dictionary(uniqueKeysWithValues: publishedPosts.map { ($0.id, $0) })
        var fallbackCounts: [String: (likes: Int?, comments: Int?)] = [:]

        if importFromInstagram {
            do {
                let remoteList = try await publisher.fetchRecentMedia(limit: 25, credentials: ig)
                for remote in remoteList {
                    fallbackCounts[remote.id] = (remote.likeCount, remote.commentsCount)
                    if var existing = mergedByID[remote.id] {
                        existing.permalink = remote.permalink ?? existing.permalink
                        existing.remoteImageURL = remote.mediaURL ?? existing.remoteImageURL
                        if !remote.caption.isEmpty {
                            existing.caption = remote.caption
                        }
                        mergedByID[remote.id] = existing
                    } else {
                        mergedByID[remote.id] = PublishedInstagramPost(
                            id: remote.id,
                            username: ig.username,
                            caption: remote.caption,
                            mediaType: remote.mediaType,
                            permalink: remote.permalink,
                            remoteImageURL: remote.mediaURL,
                            publishedAt: remote.timestamp,
                            publishedFromPhotato: false,
                            sourcePostID: nil,
                            sourcePhotoIDs: [],
                            insights: nil
                        )
                    }
                }
            } catch {
                insightsError = error.localizedDescription
                return
            }
        }

        let targets = Array(mergedByID.values).sorted { $0.publishedAt > $1.publishedAt }
        guard !targets.isEmpty else {
            applyPublishedPosts([])
            return
        }

        var updatedRecords: [PublishedInstagramPost] = []
        var firstError: String?

        // Fetch insights in bounded batches of 4 to stay polite to Meta's rate limits
        for batchStart in stride(from: 0, to: targets.count, by: 4) {
            let batch = targets[batchStart..<min(batchStart + 4, targets.count)]
            let batchResults: [(PublishedInstagramPost, String?)] = await withTaskGroup(of: (PublishedInstagramPost, String?).self) { group in
                for post in batch {
                    let counts = fallbackCounts[post.id]
                    group.addTask {
                        var copy = post
                        var likesFallback = counts?.likes ?? copy.insights?.likes
                        var commentsFallback = counts?.comments ?? copy.insights?.comments

                        if copy.permalink == nil || (counts == nil && likesFallback == nil) {
                            if let details = try? await publisher.fetchMediaDetails(mediaID: copy.id, credentials: ig) {
                                copy.permalink = details.permalink ?? copy.permalink
                                copy.remoteImageURL = details.mediaURL ?? copy.remoteImageURL
                                likesFallback = details.likeCount ?? likesFallback
                                commentsFallback = details.commentsCount ?? commentsFallback
                            }
                        }

                        do {
                            let fresh = try await publisher.fetchMediaInsights(
                                mediaID: copy.id,
                                fallbackLikes: likesFallback,
                                fallbackComments: commentsFallback,
                                credentials: ig
                            )
                            copy.insights = fresh
                            return (copy, nil)
                        } catch {
                            return (copy, error.localizedDescription)
                        }
                    }
                }
                var collected: [(PublishedInstagramPost, String?)] = []
                for await pair in group {
                    collected.append(pair)
                }
                return collected
            }

            for (post, err) in batchResults {
                updatedRecords.append(post)
                if firstError == nil, let err {
                    firstError = err
                }
            }
        }

        applyPublishedPosts(updatedRecords)
        if updatedRecords.allSatisfy({ $0.insights == nil }), let firstError {
            insightsError = firstError
        }

        let storeRef = galleryStore
        let toPersist = updatedRecords
        enqueueDiskWrite {
            for post in toPersist {
                try? storeRef.savePublishedPost(post)
            }
        }
    }

    func fetchComments(for mediaID: String) async throws -> [InstagramComment] {
        guard let ig = instagramAccount else {
            throw InstagramPublishError.invalidCredentials("Connect your Instagram account to view comments.")
        }
        let publisher = InstagramPublisher()
        return try await publisher.fetchMediaComments(mediaID: mediaID, credentials: ig)
    }

    func removeTrackedPost(id: String) {
        let remaining = publishedPosts.filter { $0.id != id }
        applyPublishedPosts(remaining)
        let storeRef = galleryStore
        enqueueDiskWrite {
            try? storeRef.deletePublishedPost(id: id)
        }
    }

    // MARK: - Single & Carousel Export

    func prepareExportJPEG() async -> Data? {
        guard let originalData else { return nil }
        isExporting = true
        defer { isExporting = false }

        do {
            let data = try await PhotoWork.renderExportJPEG(
                originalData: originalData,
                metadata: metadata,
                crop: crop.clamped(),
                mat: .white
            )
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Photato-1080x1440-\(UUID().uuidString.prefix(6)).jpg")
            try data.write(to: url, options: .atomic)
            shareFileURL = url
            return data
        } catch {
            errorMessage = "Export failed. Please try again."
            return nil
        }
    }

    func renderActivePostJPEGs() async -> [Data] {
        flushAutoSave()
        await flushDiskWrites()
        let postItems = activePostItems
        guard !postItems.isEmpty else { return [] }

        isExporting = true
        defer { isExporting = false }

        var exports: [Data] = []
        for item in postItems {
            let origURL = galleryStore.originalURL(for: item)
            guard let orig = await Task.detached(priority: .userInitiated, operation: {
                try? GalleryStore.coordinatedReadData(at: origURL)
            }).value else { continue }
            let resolvedMeta = item.id == activeItemID ? metadata : item.metadata
            let resolvedCrop = (item.id == activeItemID ? crop : item.crop).clamped()
            if let jpeg = try? await PhotoWork.renderExportJPEG(
                originalData: orig,
                metadata: resolvedMeta,
                crop: resolvedCrop,
                mat: .white
            ) {
                exports.append(jpeg)
            }
        }
        return exports
    }

    #if os(iOS)
    func exportToPhotosLibrary() async {
        guard let data = await prepareExportJPEG() else { return }
        await saveJPEGsToPhotosLibrary([data], successMessage: "Saved 1080 × 1440 to Photos")
    }

    func exportActivePostToPhotosLibrary() async {
        let jpegs = await renderActivePostJPEGs()
        guard !jpegs.isEmpty else {
            errorMessage = "Export failed. Please try again."
            return
        }
        await saveJPEGsToPhotosLibrary(jpegs, successMessage: "Saved \(jpegs.count) photos to Photos")
    }

    private func saveJPEGsToPhotosLibrary(_ jpegs: [Data], successMessage: String) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            errorMessage = "Allow Photos access in Settings to save exports directly to your library."
            return
        }

        do {
            for data in jpegs {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    request.addResource(with: .photo, data: data, options: nil)
                }
            }
            showStatus(successMessage)
        } catch {
            errorMessage = "Could not save to Photos library."
        }
    }
    #endif

    #if os(macOS)
    func exportActivePostToFolder(_ folderURL: URL) async {
        let jpegs = await renderActivePostJPEGs()
        guard !jpegs.isEmpty else {
            errorMessage = "Export failed. Please try again."
            return
        }

        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }

        let slug = activePostName
            .replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = slug.isEmpty ? "Photato" : slug

        do {
            for (idx, data) in jpegs.enumerated() {
                let filename = String(format: "%@-%02d-1080x1440.jpg", prefix, idx + 1)
                let dest = folderURL.appendingPathComponent(filename)
                try data.write(to: dest, options: .atomic)
            }
            showStatus("Exported \(jpegs.count) photos to \(folderURL.lastPathComponent)")
        } catch {
            errorMessage = "Could not save files to the selected folder."
        }
    }
    #endif

    func resetCrop() {
        crop = .identity
    }

    func showStatus(_ message: String) {
        statusTask?.cancel()
        statusMessage = message
        statusTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled {
                statusMessage = nil
            }
        }
    }

    private func readSecurityScopedData(from url: URL) -> Data? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        return try? Data(contentsOf: url)
    }
}

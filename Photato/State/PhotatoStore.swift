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
    let galleryStore: GalleryStore

    var items: [FramedPhoto] = []
    var posts: [PhotoPost] = []

    struct PendingSlideEdit: Equatable {
        var metadata: PhotoMetadata
        var crop: CropState
    }

    var activeItemID: UUID?
    var activePostID: UUID?
    var activePostName: String = ""
    var activePostPhotoIDs: [UUID] = []
    var slideChangeToken: Int = 0
    var pendingSlideEdits: [UUID: PendingSlideEdit] = [:]

    var originalData: Data?
    var previewImage: CGImage?
    var activeAura: PhotoAuraPalette = .neutralWarm
    var metadata: PhotoMetadata = .empty
    var crop: CropState = .identity
    var mat: MatStyle = .white

    var isLoadingPhoto = false
    var isImportingBatch = false
    var isSaving = false
    var importProgressMessage: String?
    var importProgressFraction: Double?
    var isExporting = false
    var didJustSave = false
    var saveLabelShowsSaved = false
    var saveFeedbackCount = 0
    var statusMessage: String?
    var errorMessage: String?
    var shareFileURL: URL?

    private var statusTask: Task<Void, Never>?
    private var savedBadgeTask: Task<Void, Never>?

    init(galleryStore: GalleryStore = GalleryStore(rootURL: GalleryStore.defaultRootURL())) {
        self.galleryStore = galleryStore
        reloadGallery()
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

    /// True if the active photo is unsaved or has changes relative to disk, or if any other slide in the post has unsaved edits.
    var hasUnsavedChanges: Bool {
        guard hasPhoto else { return false }
        guard let activeItemID else { return true }
        if activeSlideDiffersFromSaved(id: activeItemID) {
            return true
        }
        return pendingSlideEdits.contains { id, _ in id != activeItemID }
    }

    var shouldShowSaveButton: Bool {
        hasUnsavedChanges || didJustSave
    }

    var showsSavedConfirmation: Bool {
        saveLabelShowsSaved && !hasUnsavedChanges
    }

    private func activeSlideDiffersFromSaved(id: UUID) -> Bool {
        guard let saved = items.first(where: { $0.id == id }) else { return true }
        return metadata != saved.metadata || cropsDiffer(crop.clamped(), saved.crop.clamped())
    }

    private func cropsDiffer(_ lhs: CropState, _ rhs: CropState) -> Bool {
        abs(lhs.zoom - rhs.zoom) > 1e-6
            || abs(lhs.panX - rhs.panX) > 1e-6
            || abs(lhs.panY - rhs.panY) > 1e-6
    }

    /// Gallery feed ordered by most recently updated, grouping post photos into stacked post cards.
    var galleryEntries: [GalleryEntry] {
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

        return entries.sorted { $0.updatedAt > $1.updatedAt }
    }

    var ungroupedItems: [FramedPhoto] {
        let groupedIDs = Set(posts.flatMap(\.photoIDs))
        return items.filter { !groupedIDs.contains($0.id) }
    }

    func reloadGallery() {
        let catalog = (try? galleryStore.loadCatalog()) ?? GalleryCatalog()
        items = catalog.items
        posts = catalog.posts

        if let activePostID, let refreshed = posts.first(where: { $0.id == activePostID }) {
            activePostName = refreshed.name
            activePostPhotoIDs = refreshed.photoIDs
        }
    }

    // MARK: - Single & Batch Import

    func importPhoto(data: Data) async {
        isLoadingPhoto = true
        errorMessage = nil
        defer { isLoadingPhoto = false }

        guard let loaded = await PhotoWork.decode(data: data) else {
            errorMessage = "Could not read that image. Try a JPEG, HEIC, PNG, or RAW photo."
            return
        }

        activePostID = nil
        activePostName = ""
        activePostPhotoIDs = []
        pendingSlideEdits = [:]
        activeItemID = nil
        originalData = loaded.originalData
        previewImage = loaded.previewImage
        activeAura = loaded.aura
        metadata = loaded.metadata
        crop = .identity
        mat = .white
        didJustSave = false
        saveLabelShowsSaved = false
        shareFileURL = nil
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

        var savedIDs: [UUID] = []
        for (idx, data) in dataList.enumerated() {
            updateImportProgress(completed: idx, total: dataList.count, verb: "Framing")
            guard let loaded = await PhotoWork.decode(data: data) else { continue }
            let thumb = await PhotoWork.renderThumbnail(
                originalData: loaded.originalData,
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
        stashActiveSlideEditIfDirty()
        errorMessage = nil
        updateImportProgress(completed: 0, total: dataList.count, verb: "Adding")
        defer { finishImportProgress() }

        var addedIDs: [UUID] = []
        for (idx, data) in dataList.enumerated() {
            updateImportProgress(completed: idx, total: dataList.count, verb: "Adding")
            guard let loaded = await PhotoWork.decode(data: data) else { continue }
            let thumb = await PhotoWork.renderThumbnail(
                originalData: loaded.originalData,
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
        activePostID = nil
        activePostName = ""
        activePostPhotoIDs = []
        pendingSlideEdits = [:]
        await loadSlideItem(id: item.id)
    }

    func openPost(_ post: PhotoPost) async {
        activePostID = post.id
        activePostName = post.name
        activePostPhotoIDs = post.photoIDs
        pendingSlideEdits = [:]
        if let firstID = post.photoIDs.first {
            await loadSlideItem(id: firstID)
        }
    }

    func switchSlide(to itemID: UUID) async {
        guard itemID != activeItemID else { return }
        stashActiveSlideEditIfDirty()
        await loadSlideItem(id: itemID, animateSlide: true)
    }

    private func stashActiveSlideEditIfDirty() {
        guard let activeItemID else { return }
        if activeSlideDiffersFromSaved(id: activeItemID) {
            pendingSlideEdits[activeItemID] = PendingSlideEdit(
                metadata: metadata,
                crop: crop.clamped()
            )
        } else {
            pendingSlideEdits.removeValue(forKey: activeItemID)
        }
    }

    private func loadSlideItem(id: UUID, animateSlide: Bool = false) async {
        guard let item = items.first(where: { $0.id == id }) else { return }
        isLoadingPhoto = true
        errorMessage = nil
        defer { isLoadingPhoto = false }

        do {
            let data = try galleryStore.originalData(for: item)
            guard let loaded = await PhotoWork.decode(data: data) else {
                errorMessage = "Could not load original photo from gallery."
                return
            }
            let pending = pendingSlideEdits.removeValue(forKey: item.id)
            activeItemID = item.id
            originalData = data
            previewImage = loaded.previewImage
            activeAura = loaded.aura
            metadata = pending?.metadata ?? item.metadata
            crop = pending?.crop ?? item.crop
            mat = .white
            didJustSave = false
            saveLabelShowsSaved = false
            shareFileURL = nil
            if animateSlide {
                slideChangeToken += 1
            }
        } catch {
            errorMessage = "Saved photo file could not be read."
        }
    }

    // MARK: - Saving & Post Management

    func saveToGallery() async {
        guard let originalData, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            // 1. Save active photo if new or modified
            if let existingID = activeItemID {
                if activeSlideDiffersFromSaved(id: existingID),
                   var existing = items.first(where: { $0.id == existingID }) {
                    let thumb = await PhotoWork.renderThumbnail(
                        originalData: originalData,
                        metadata: metadata,
                        crop: crop,
                        mat: .white
                    )
                    existing.metadata = metadata
                    existing.crop = crop.clamped()
                    existing.mat = .white
                    _ = try galleryStore.update(item: existing, thumbnailData: thumb)
                }
                pendingSlideEdits.removeValue(forKey: existingID)
            } else {
                let thumb = await PhotoWork.renderThumbnail(
                    originalData: originalData,
                    metadata: metadata,
                    crop: crop,
                    mat: .white
                )
                let newItem = FramedPhoto(metadata: metadata, crop: crop.clamped(), mat: .white)
                let saved = try galleryStore.save(originalData: originalData, item: newItem, thumbnailData: thumb)
                activeItemID = saved.id
            }

            // 2. Persist any other dirty slides in the current Post
            let dirtyOthers = pendingSlideEdits
            for (slideID, edit) in dirtyOthers {
                guard var existing = items.first(where: { $0.id == slideID }),
                      let orig = try? galleryStore.originalData(for: existing) else { continue }
                let thumb = await PhotoWork.renderThumbnail(
                    originalData: orig,
                    metadata: edit.metadata,
                    crop: edit.crop,
                    mat: .white
                )
                existing.metadata = edit.metadata
                existing.crop = edit.crop.clamped()
                existing.mat = .white
                _ = try galleryStore.update(item: existing, thumbnailData: thumb)
            }
            pendingSlideEdits.removeAll()

            reloadGallery()
            triggerSavedCelebration()
        } catch {
            errorMessage = "Could not save to gallery."
        }
    }

    @discardableResult
    func createPostFromSelection(name: String, photoIDs: [UUID]) -> PhotoPost? {
        guard !photoIDs.isEmpty else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmed.isEmpty ? "Untitled Post" : trimmed
        do {
            let post = try galleryStore.createPost(name: resolvedName, photoIDs: photoIDs)
            reloadGallery()
            return post
        } catch {
            errorMessage = "Could not group photos into post."
            return nil
        }
    }

    func renamePost(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let updated = try? galleryStore.renamePost(id: id, name: trimmed) {
            if activePostID == id {
                activePostName = updated.name
            }
            reloadGallery()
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
        if let updated = try? galleryStore.updatePostPhotos(id: postID, photoIDs: reordered) {
            activePostPhotoIDs = updated.photoIDs
            reloadGallery()
        }
    }

    func removeSlideFromActivePost(id: UUID) async {
        guard let postID = activePostID else { return }
        pendingSlideEdits.removeValue(forKey: id)
        var remaining = activePostPhotoIDs
        remaining.removeAll { $0 == id }
        if remaining.isEmpty {
            try? galleryStore.ungroupPost(id: postID)
            activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
            pendingSlideEdits = [:]
            reloadGallery()
            return
        }
        if let updated = try? galleryStore.updatePostPhotos(id: postID, photoIDs: remaining) {
            activePostPhotoIDs = updated.photoIDs
            reloadGallery()
            if activeItemID == id, let nextID = updated.photoIDs.first {
                await loadSlideItem(id: nextID)
            }
        }
    }

    func ungroupPost(_ post: PhotoPost) {
        try? galleryStore.ungroupPost(id: post.id)
        if activePostID == post.id {
            activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
            pendingSlideEdits = [:]
        }
        reloadGallery()
    }

    func deletePost(_ post: PhotoPost) {
        try? galleryStore.deletePost(id: post.id)
        if activePostID == post.id {
            activePostID = nil
            activePostName = ""
            activePostPhotoIDs = []
            pendingSlideEdits = [:]
            activeItemID = nil
        }
        reloadGallery()
    }

    func deleteItem(_ item: FramedPhoto) {
        try? galleryStore.delete(id: item.id)
        pendingSlideEdits.removeValue(forKey: item.id)
        if activeItemID == item.id {
            activeItemID = nil
        }
        reloadGallery()
    }

    func deleteEntries(ids: [UUID]) {
        let idSet = Set(ids)
        for post in posts where idSet.contains(post.id) {
            try? galleryStore.deletePost(id: post.id)
            if activePostID == post.id {
                activePostID = nil
                activePostName = ""
                activePostPhotoIDs = []
                pendingSlideEdits = [:]
                activeItemID = nil
            }
        }
        for item in items where idSet.contains(item.id) {
            try? galleryStore.delete(id: item.id)
            pendingSlideEdits.removeValue(forKey: item.id)
            if activeItemID == item.id {
                activeItemID = nil
            }
        }
        reloadGallery()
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
        let postItems = activePostItems
        guard !postItems.isEmpty else { return [] }

        isExporting = true
        defer { isExporting = false }

        var exports: [Data] = []
        for item in postItems {
            guard let orig = try? galleryStore.originalData(for: item) else { continue }
            let resolvedMeta: PhotoMetadata
            let resolvedCrop: CropState
            if item.id == activeItemID {
                resolvedMeta = metadata
                resolvedCrop = crop.clamped()
            } else if let pending = pendingSlideEdits[item.id] {
                resolvedMeta = pending.metadata
                resolvedCrop = pending.crop.clamped()
            } else {
                resolvedMeta = item.metadata
                resolvedCrop = item.crop.clamped()
            }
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

    private func triggerSavedCelebration() {
        saveFeedbackCount += 1
        savedBadgeTask?.cancel()
        saveLabelShowsSaved = true
        didJustSave = true
        savedBadgeTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            didJustSave = false
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled && !didJustSave && !hasUnsavedChanges {
                saveLabelShowsSaved = false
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

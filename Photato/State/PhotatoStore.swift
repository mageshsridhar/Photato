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

/// Main-actor UI state store for Photato (shared across iPhone, iPad, and Mac).
@Observable
final class PhotatoStore {
    let galleryStore: GalleryStore

    var items: [FramedPhoto] = []
    var activeItemID: UUID?
    var originalData: Data?
    var previewImage: CGImage?
    var activeAura: PhotoAuraPalette = .neutralWarm
    var metadata: PhotoMetadata = .empty
    var crop: CropState = .identity
    var mat: MatStyle = .white

    var isLoadingPhoto = false
    var isExporting = false
    var didJustSave = false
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

    func reloadGallery() {
        items = (try? galleryStore.loadItems()) ?? []
    }

    func importPhoto(data: Data) async {
        isLoadingPhoto = true
        errorMessage = nil
        defer { isLoadingPhoto = false }

        guard let loaded = await PhotoWork.decode(data: data) else {
            errorMessage = "Could not read that image. Try a JPEG, HEIC, PNG, or RAW photo."
            return
        }

        activeItemID = nil
        originalData = loaded.originalData
        previewImage = loaded.previewImage
        activeAura = loaded.aura
        metadata = loaded.metadata
        crop = .identity
        didJustSave = false
        shareFileURL = nil
    }

    func importPhoto(from url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            await importPhoto(data: data)
        } catch {
            errorMessage = "Unable to open the selected file."
        }
    }

    func loadSample(_ sample: SamplePhotoGenerator.Sample) async {
        guard let data = SamplePhotoGenerator.makeJPEG(sample: sample) else { return }
        await importPhoto(data: data)
    }

    func openSavedItem(_ item: FramedPhoto) async {
        isLoadingPhoto = true
        errorMessage = nil
        defer { isLoadingPhoto = false }

        do {
            let data = try galleryStore.originalData(for: item)
            guard let loaded = await PhotoWork.decode(data: data) else {
                errorMessage = "Could not load original photo from gallery."
                return
            }
            activeItemID = item.id
            originalData = data
            previewImage = loaded.previewImage
            activeAura = loaded.aura
            metadata = item.metadata
            crop = item.crop
            mat = .white
            didJustSave = false
            shareFileURL = nil
        } catch {
            errorMessage = "Saved photo file could not be read."
        }
    }

    func saveToGallery() async {
        guard let originalData else { return }
        let thumb = await PhotoWork.renderThumbnail(
            originalData: originalData,
            metadata: metadata,
            crop: crop,
            mat: mat
        )

        do {
            if let existingID = activeItemID,
               var existing = items.first(where: { $0.id == existingID }) {
                existing.metadata = metadata
                existing.crop = crop.clamped()
                existing.mat = mat
                _ = try galleryStore.update(item: existing, thumbnailData: thumb)
            } else {
                let newItem = FramedPhoto(metadata: metadata, crop: crop.clamped(), mat: mat)
                let saved = try galleryStore.save(originalData: originalData, item: newItem, thumbnailData: thumb)
                activeItemID = saved.id
            }
            reloadGallery()
            triggerSavedCelebration()
        } catch {
            errorMessage = "Could not save to gallery."
        }
    }

    private func triggerSavedCelebration() {
        saveFeedbackCount += 1
        savedBadgeTask?.cancel()
        didJustSave = true
        savedBadgeTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled {
                didJustSave = false
            }
        }
    }

    func deleteItem(_ item: FramedPhoto) {
        try? galleryStore.delete(id: item.id)
        if activeItemID == item.id {
            activeItemID = nil
        }
        reloadGallery()
    }

    func prepareExportJPEG() async -> Data? {
        guard let originalData else { return nil }
        isExporting = true
        defer { isExporting = false }

        do {
            let data = try await PhotoWork.renderExportJPEG(
                originalData: originalData,
                metadata: metadata,
                crop: crop.clamped(),
                mat: mat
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

    #if os(iOS)
    func exportToPhotosLibrary() async {
        guard let data = await prepareExportJPEG() else { return }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            errorMessage = "Allow Photos access in Settings to save exports directly to your library."
            return
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
            showStatus("Saved 1080 × 1440 to Photos")
        } catch {
            errorMessage = "Could not save to Photos library."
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
}

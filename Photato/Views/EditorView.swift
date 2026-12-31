import PhotatoCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum EditorTool: String, CaseIterable, Identifiable {
    case frame
    case exif

    var id: String { rawValue }

    var label: String {
        switch self {
        case .frame: "Frame"
        case .exif: "EXIF"
        }
    }

    var systemImage: String {
        switch self {
        case .frame: "crop"
        case .exif: "info.circle"
        }
    }
}

struct EditorView: View {
    @Bindable var store: PhotatoStore
    var onOpenGallery: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedTool: EditorTool = .frame
    @State private var pickerItem: PhotosPickerItem?
    @State private var isShowingFileImporter = false
    @State private var isShowingFileExporter = false
    @State private var exportDocument: ExportedJPEGDocument?

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 16) {
                if store.isLoadingPhoto {
                    loadingSkeleton
                } else if let previewImage = store.previewImage {
                    RibbonPreviewView(
                        image: previewImage,
                        metadata: store.metadata,
                        mat: store.mat,
                        crop: $store.crop
                    )
                    .frame(maxWidth: 460, maxHeight: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)

                    bottomControls
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let status = store.statusMessage {
                statusToast(status)
                    .padding(.bottom, 18)
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.24, extraBounce: 0), value: store.statusMessage)
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button(action: onOpenGallery) {
                    Label {
                        HStack(spacing: 4) {
                            Text("Gallery")
                            if !store.items.isEmpty {
                                Text("\(store.items.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "square.grid.2x2")
                    }
                }
                .accessibilityIdentifier("openGalleryButton")

                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Import Photo from Library")
                .accessibilityIdentifier("importPhotoButton")

                #if os(macOS)
                Button {
                    isShowingFileImporter = true
                } label: {
                    Image(systemName: "folder")
                }
                .accessibilityLabel("Open Photo File")
                .keyboardShortcut("o", modifiers: .command)
                #endif
            }

            ToolbarItem(placement: .principal) {
                #if os(iOS)
                Text("3:4")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("3 by 4, 1080 by 1440 pixels")
                #else
                Text("3:4 · 1080 × 1440")
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                #endif
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if store.hasPhoto {
                    Button("Save") {
                        Task { await store.saveToGallery() }
                    }
                    .keyboardShortcut("s", modifiers: .command)
                    .accessibilityIdentifier("saveToGalleryButton")

                    exportControl
                }
            }
        }
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await store.importPhoto(data: data)
                }
                pickerItem = nil
            }
        }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.image]
        ) { result in
            if case .success(let url) = result {
                Task { await store.importPhoto(from: url) }
            }
        }
        .fileExporter(
            isPresented: $isShowingFileExporter,
            document: exportDocument,
            contentType: .jpeg,
            defaultFilename: "Photato-1080x1440"
        ) { result in
            if case .success = result {
                store.showStatus("Exported 1080 × 1440 JPEG")
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first else { return false }
            Task { await store.importPhoto(from: first) }
            return true
        }
        .alert("Couldn't Complete Action", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var exportControl: some View {
        #if os(iOS)
        Menu {
            Button {
                Task { await store.exportToPhotosLibrary() }
            } label: {
                Label("Save to Photos", systemImage: "square.and.arrow.down")
            }

            Button {
                Task {
                    if let data = await store.prepareExportJPEG() {
                        exportDocument = ExportedJPEGDocument(data: data)
                        isShowingFileExporter = true
                    }
                }
            } label: {
                Label("Save to Files", systemImage: "folder")
            }

            if let url = store.shareFileURL {
                ShareLink(item: url) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            if store.isExporting {
                ProgressView()
            } else {
                Text("Export")
                    .fontWeight(.semibold)
            }
        }
        .accessibilityIdentifier("exportButton")
        #else
        Button {
            Task {
                if let data = await store.prepareExportJPEG() {
                    exportDocument = ExportedJPEGDocument(data: data)
                    isShowingFileExporter = true
                }
            }
        } label: {
            if store.isExporting {
                ProgressView().controlSize(.small)
            } else {
                Text("Export")
                    .fontWeight(.semibold)
            }
        }
        .keyboardShortcut("e", modifiers: .command)
        .accessibilityIdentifier("exportButton")
        #endif
    }

    private var bottomControls: some View {
        VStack(spacing: 12) {
            Group {
                switch selectedTool {
                case .frame:
                    frameTray
                case .exif:
                    exifTray
                }
            }
            .frame(maxWidth: 480)

            Picker("Tool", selection: $selectedTool) {
                ForEach(EditorTool.allCases) { tool in
                    Label(tool.label, systemImage: tool.systemImage).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 240)
            .accessibilityIdentifier("editorToolPicker")
        }
    }

    private var frameTray: some View {
        VStack(spacing: 10) {
            Picker("Mat Color", selection: $store.mat) {
                ForEach(MatStyle.allCases) { mat in
                    Text(mat.displayName).tag(mat)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("matStylePicker")

            HStack(spacing: 10) {
                Text(String(format: "%.2f×", store.crop.zoom))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 40, alignment: .leading)

                Slider(value: $store.crop.zoom, in: CropState.minZoom...CropState.maxZoom)
                    .accessibilityLabel("Crop Zoom")
                    .accessibilityIdentifier("cropZoomSlider")

                Button("Reset") {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .snappy(duration: 0.24, extraBounce: 0)) {
                        store.resetCrop()
                    }
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut("0", modifiers: .command)
                .disabled(store.crop == .identity)
                .accessibilityIdentifier("resetCropButton")
            }
        }
    }

    private var exifTray: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                exifField("Device", text: $store.metadata.device)
                exifField("Lens", text: $store.metadata.lens)

                Picker("Device Icon", selection: Binding(
                    get: { store.metadata.resolvedDeviceKind },
                    set: { store.metadata.deviceKindOverride = $0 }
                )) {
                    Image(systemName: "camera").tag(DeviceKind.camera)
                    Image(systemName: "iphone").tag(DeviceKind.phone)
                }
                .pickerStyle(.segmented)
                .frame(width: 84)
                .accessibilityLabel("Device Icon Type")
            }

            HStack(spacing: 8) {
                exifField("Aperture", text: $store.metadata.aperture)
                exifField("Shutter", text: $store.metadata.shutterSpeed)
                exifField("ISO", text: $store.metadata.iso)
            }
        }
    }

    private func exifField(_ label: String, text: Binding<String>) -> some View {
        TextField(label, text: text)
            .textFieldStyle(.roundedBorder)
            .font(.footnote.monospacedDigit())
            .accessibilityLabel(label)
    }

    private var loadingSkeleton: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(.quaternary)
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .frame(maxWidth: 380)
            .overlay {
                ProgressView()
            }
            .padding(24)
            .accessibilityLabel("Loading photograph")
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.artframe")
                .font(.system(size: 44, weight: .ultraLight))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Frame a Photograph")
                    .font(.title3.weight(.semibold))
                Text("Reads EXIF automatically for a clean 3:4 Instagram mat.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            HStack(spacing: 12) {
                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Label("Choose Photo", systemImage: "photo.on.rectangle")
                        .fontWeight(.medium)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("emptyChoosePhotoButton")

                #if os(macOS)
                Button {
                    isShowingFileImporter = true
                } label: {
                    Label("Open File", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                #endif
            }

            HStack(spacing: 16) {
                Button("Try Camera Sample") {
                    Task { await store.loadSample(.coastalDusk) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("sampleCameraButton")

                Button("Try iPhone Sample") {
                    Task { await store.loadSample(.concreteLight) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("samplePhoneButton")
            }
            .padding(.top, 4)
        }
        .padding(32)
    }

    private func statusToast(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
            .accessibilityAddTraits(.isStaticText)
    }
}

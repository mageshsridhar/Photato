import PhotatoCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @Bindable var store: PhotatoStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingExifSheet = false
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
                        mat: .white,
                        crop: $store.crop
                    )
                    .frame(maxWidth: 460, maxHeight: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)

                    bottomActionBar
                        .padding(.horizontal, 20)
                        .padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let status = store.statusMessage {
                statusToast(status)
                    .padding(.bottom, 74)
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .snappy(duration: 0.24, extraBounce: 0), value: store.statusMessage)
        .onAppear {
            store.mat = .white
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $isShowingExifSheet) {
            ExifEditorSheet(metadata: $store.metadata)
                .presentationDetents([.fraction(0.62), .large])
                .presentationDragIndicator(.visible)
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

    /// Bottom thumb-reachable Liquid Glass bar: EXIF (+ optional Reset / macOS zoom) left, Share + Save right.
    private var bottomActionBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 14) {
                    Button {
                        isShowingExifSheet = true
                    } label: {
                        Label("EXIF", systemImage: "info.circle")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("editExifButton")

                    #if os(macOS)
                    Divider().frame(height: 16)

                    HStack(spacing: 6) {
                        Text(String(format: "%.2f×", store.crop.zoom))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 38, alignment: .leading)

                        Slider(value: $store.crop.zoom, in: CropState.minZoom...CropState.maxZoom)
                            .frame(width: 110)
                            .accessibilityLabel("Crop Zoom")
                    }
                    #endif

                    if store.crop != .identity {
                        Divider().frame(height: 16)

                        Button {
                            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .snappy(duration: 0.24, extraBounce: 0)) {
                                store.resetCrop()
                            }
                        } label: {
                            Label("Reset", systemImage: "arrow.counterclockwise")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("0", modifiers: .command)
                        .accessibilityIdentifier("resetCropButton")
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
                .animation(reduceMotion ? .easeOut(duration: 0.14) : .snappy(duration: 0.22, extraBounce: 0), value: store.crop != .identity)

                Spacer(minLength: 8)

                exportControl

                Button {
                    Task { await store.saveToGallery() }
                } label: {
                    Text("Save")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityIdentifier("saveToGalleryButton")
            }
        }
        .frame(maxWidth: 460)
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
            Group {
                if store.isExporting {
                    ProgressView()
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .medium))
                }
            }
            .foregroundStyle(.primary)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .tint(.primary)
        .accessibilityLabel("Export for Instagram")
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
            Group {
                if store.isExporting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .medium))
                }
            }
            .frame(width: 38, height: 38)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("e", modifiers: .command)
        .accessibilityLabel("Export 1080 by 1440 JPEG")
        .accessibilityIdentifier("exportButton")
        #endif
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

    private func statusToast(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .accessibilityAddTraits(.isStaticText)
    }
}

private struct ExifEditorSheet: View {
    @Binding var metadata: PhotoMetadata
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Camera") {
                    LabeledContent("Device") {
                        TextField("Camera or iPhone", text: $metadata.device)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Lens") {
                        TextField("e.g. 35mm", text: $metadata.lens)
                            .multilineTextAlignment(.trailing)
                    }

                    Picker("Icon", selection: Binding(
                        get: { metadata.resolvedDeviceKind },
                        set: { metadata.deviceKindOverride = $0 }
                    )) {
                        Label("Camera", systemImage: "camera").tag(DeviceKind.camera)
                        Label("Phone", systemImage: "iphone").tag(DeviceKind.phone)
                    }
                    .pickerStyle(.segmented)
                }

                Section("Exposure") {
                    LabeledContent("Aperture") {
                        TextField("e.g. ƒ/2.0", text: $metadata.aperture)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Shutter") {
                        TextField("e.g. 1/1250s", text: $metadata.shutterSpeed)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("ISO") {
                        TextField("e.g. ISO 100", text: $metadata.iso)
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            .navigationTitle("EXIF Details")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 340)
        #endif
    }
}

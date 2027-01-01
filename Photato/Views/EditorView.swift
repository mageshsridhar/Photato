import PhotatoCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct EditorView: View {
    @Bindable var store: PhotatoStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @State private var isShowingExifSheet = false
    @State private var isShowingInspector = true
    @State private var isShowingFileExporter = false
    @State private var isShowingFolderExporter = false
    @State private var exportDocument: ExportedJPEGDocument?
    @State private var shutterFlashOpacity: Double = 0
    @State private var appendPickerItems: [PhotosPickerItem] = []
    @State private var isShowingRenamePostAlert = false
    @State private var renamePostDraft = ""
    @State private var pendingDeleteSlide: FramedPhoto?
    @State private var slideDirection: Int = 1

    private var usesInspectorSidebar: Bool {
        #if os(macOS)
        true
        #else
        horizontalSizeClass == .regular
        #endif
    }

    private var slideTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let insertionEdge: Edge = slideDirection >= 0 ? .trailing : .leading
        let removalEdge: Edge = slideDirection >= 0 ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            AmbientPhotoAuraBackground(palette: store.activeAura)
                .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: store.activeAura)

            HStack(spacing: 0) {
                VStack(spacing: usesInspectorSidebar ? 12 : 14) {
                    if store.isLoadingPhoto && store.previewImage == nil {
                        loadingSkeleton
                    } else if let previewImage = store.previewImage {
                        ZStack {
                            RibbonPreviewView(
                                image: previewImage,
                                metadata: store.metadata,
                                mat: .white,
                                crop: $store.crop
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(Color.white)
                                    .opacity(shutterFlashOpacity)
                                    .allowsHitTesting(false)
                            }
                            .frame(maxWidth: usesInspectorSidebar ? .infinity : 460, maxHeight: .infinity)
                            .padding(.horizontal, usesInspectorSidebar ? 28 : 18)
                            .padding(.top, usesInspectorSidebar ? 10 : 4)
                            .padding(.bottom, usesInspectorSidebar && !store.isEditingPost ? 20 : 0)
                            .id(store.slideChangeToken)
                            .transition(slideTransition)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: store.slideChangeToken)

                        if store.isEditingPost {
                            postFilmstrip
                                .padding(.horizontal, 18)
                                .padding(.bottom, usesInspectorSidebar ? 16 : 0)
                        }

                        if !usesInspectorSidebar {
                            bottomActionBar
                                .padding(.horizontal, 20)
                                .padding(.bottom, 10)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if usesInspectorSidebar && store.hasPhoto && isShowingInspector {
                    ExifInspectorView(
                        store: store,
                        reduceMotion: reduceMotion,
                        onExportCurrentFile: triggerFileExport,
                        onExportPostFolder: { isShowingFolderExporter = true }
                    )
                    .frame(width: 304)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: .black.opacity(0.14), radius: 22, y: 10)
                    .padding(.trailing, 16)
                    .padding(.vertical, 14)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: isShowingInspector)

            if let status = store.statusMessage {
                statusToast(status)
                    .padding(.bottom, usesInspectorSidebar ? (store.isEditingPost ? 88 : 24) : 74)
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .move(edge: .bottom)))
            }

            if store.isImportingBatch {
                ImportProgressOverlay(
                    message: store.importProgressMessage ?? "Importing photos…",
                    fraction: store.importProgressFraction
                )
                .transition(.opacity)
            }
        }
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.statusMessage)
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.isImportingBatch)
        .sensoryFeedback(.success, trigger: store.saveFeedbackCount)
        .onChange(of: store.saveFeedbackCount) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: PhotatoMotion.quick)) {
                shutterFlashOpacity = 0.55
            }
            Task {
                try? await Task.sleep(for: .milliseconds(75))
                withAnimation(.easeOut(duration: PhotatoMotion.standard)) {
                    shutterFlashOpacity = 0
                }
            }
        }
        .onChange(of: appendPickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let captured = newItems
            appendPickerItems = []
            Task {
                store.updateImportProgress(completed: 0, total: captured.count, verb: "Loading")
                var loaded: [Data] = []
                for (idx, item) in captured.enumerated() {
                    store.updateImportProgress(completed: idx, total: captured.count, verb: "Loading")
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        loaded.append(data)
                    }
                }
                if loaded.isEmpty {
                    store.finishImportProgress()
                } else {
                    await store.appendPhotosToActivePost(dataList: loaded)
                }
            }
        }
        .onAppear {
            store.mat = .white
        }
        .navigationTitle(store.isEditingPost ? (store.activePostName.isEmpty ? "Untitled Post" : store.activePostName) : "")
        #if os(macOS)
        .navigationSubtitle(store.isEditingPost ? "\(store.activeSlideIndex + 1) of \(store.activePostPhotoIDs.count)" : "")
        #else
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            #if os(iOS)
            if store.isEditingPost {
                ToolbarItem(placement: .principal) {
                    Button {
                        renamePostDraft = store.activePostName
                        isShowingRenamePostAlert = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(store.activePostName.isEmpty ? "Untitled Post" : store.activePostName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(store.activeSlideIndex + 1)/\(store.activePostPhotoIDs.count)")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(store.activePostName), slide \(store.activeSlideIndex + 1) of \(store.activePostPhotoIDs.count)")
                    .accessibilityHint("Tap to rename this post.")
                }
            }
            #endif

            if usesInspectorSidebar && store.hasPhoto {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                            isShowingInspector.toggle()
                        }
                    } label: {
                        Image(systemName: "sidebar.right")
                    }
                    .accessibilityLabel(isShowingInspector ? "Hide Sidebar" : "Show Sidebar")
                    .accessibilityIdentifier("toggleSidebarButton")
                }
            }
        }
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
        #if os(macOS)
        .fileImporter(
            isPresented: $isShowingFolderExporter,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let folder = urls.first {
                Task { await store.exportActivePostToFolder(folder) }
            }
        }
        #endif
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            let loaded = store.readDataFromURLs(urls)
            guard !loaded.isEmpty else { return false }
            if store.isEditingPost {
                Task { await store.appendPhotosToActivePost(dataList: loaded) }
            } else if let first = loaded.first {
                Task { await store.importPhoto(data: first) }
            }
            return true
        }
        .alert("Rename Post", isPresented: $isShowingRenamePostAlert) {
            TextField("Post name", text: $renamePostDraft)
            Button("Save") {
                if let postID = store.activePostID {
                    store.renamePost(id: postID, name: renamePostDraft)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete Photo?",
            isPresented: Binding(
                get: { pendingDeleteSlide != nil },
                set: { if !$0 { pendingDeleteSlide = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let slide = pendingDeleteSlide {
                Button("Delete Photo", role: .destructive) {
                    Task {
                        await store.removeSlideFromActivePost(id: slide.id)
                        store.deleteItem(slide)
                    }
                    pendingDeleteSlide = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteSlide = nil
                }
            }
        } message: {
            Text("This removes the photo from your Photato gallery. Your original in Photos is untouched.")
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

    private func triggerFileExport() {
        Task {
            if let data = await store.prepareExportJPEG() {
                exportDocument = ExportedJPEGDocument(data: data)
                isShowingFileExporter = true
            }
        }
    }

    private func navigateToSlide(index: Int, id: UUID) {
        slideDirection = index >= store.activeSlideIndex ? 1 : -1
        Task { await store.switchSlide(to: id) }
    }

    private func stepSlide(by delta: Int) {
        let items = store.activePostItems
        let nextIndex = store.activeSlideIndex + delta
        guard items.indices.contains(nextIndex) else { return }
        navigateToSlide(index: nextIndex, id: items[nextIndex].id)
    }

    /// Compact translucent carousel filmstrip for navigating, reordering, and adding photos in a Post.
    private var postFilmstrip: some View {
        HStack(spacing: 8) {
            if store.activePostItems.count > 1 {
                Button {
                    stepSlide(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(store.activeSlideIndex > 0 ? .primary : .quaternary)
                .disabled(store.activeSlideIndex <= 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityLabel("Previous Slide")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(store.activePostItems.enumerated()), id: \.element.id) { index, item in
                        let isSelected = item.id == store.activeItemID
                        Button {
                            navigateToSlide(index: index, id: item.id)
                        } label: {
                            ThumbnailImageView(
                                url: store.galleryStore.thumbnailURL(for: item),
                                cacheKey: "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)"
                            )
                            .frame(width: 34, height: 45)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.black.opacity(0.10), lineWidth: isSelected ? 2 : 0.75)
                            }
                            .scaleEffect(isSelected ? 1.06 : 0.96)
                            .opacity(isSelected ? 1.0 : 0.72)
                            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: isSelected)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if index > 0 {
                                Button {
                                    store.moveSlideInActivePost(id: item.id, offset: -1)
                                } label: {
                                    Label("Move Earlier", systemImage: "arrow.left")
                                }
                            }

                            if index < store.activePostItems.count - 1 {
                                Button {
                                    store.moveSlideInActivePost(id: item.id, offset: 1)
                                } label: {
                                    Label("Move Later", systemImage: "arrow.right")
                                }
                            }

                            Divider()

                            Button {
                                Task { await store.removeSlideFromActivePost(id: item.id) }
                            } label: {
                                Label("Remove from Post", systemImage: "minus.circle")
                            }

                            Button(role: .destructive) {
                                pendingDeleteSlide = item
                            } label: {
                                Label("Delete Photo", systemImage: "trash")
                            }
                        }
                        .accessibilityLabel("Slide \(index + 1) of \(store.activePostItems.count)")
                    }

                    PhotosPicker(
                        selection: $appendPickerItems,
                        maxSelectionCount: 20,
                        selectionBehavior: .ordered,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                            .frame(width: 34, height: 45)
                            .overlay {
                                Image(systemName: "plus")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                    }
                    .accessibilityLabel("Add Photos to Post")
                    .accessibilityIdentifier("appendToPostButton")
                }
                .padding(.vertical, 7)
            }
            .fixedSize(horizontal: false, vertical: true)

            if store.activePostItems.count > 1 {
                Button {
                    stepSlide(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(store.activeSlideIndex < store.activePostItems.count - 1 ? .primary : .quaternary)
                .disabled(store.activeSlideIndex >= store.activePostItems.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityLabel("Next Slide")
            }
        }
        .padding(.horizontal, 10)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .frame(maxWidth: 460)
    }

    /// Bottom thumb-reachable Liquid Glass bar on iPhone (compact width): EXIF (+ optional Reset) left, Share + Save right.
    private var bottomActionBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        isShowingExifSheet = true
                    } label: {
                        Label("EXIF", systemImage: "info.circle")
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit EXIF Details")
                    .accessibilityIdentifier("editExifButton")

                    if store.crop != .identity {
                        Divider().frame(height: 16)

                        Button {
                            withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                                store.resetCrop()
                            }
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.subheadline.weight(.medium))
                                .frame(minWidth: 24, minHeight: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("0", modifiers: .command)
                        .accessibilityLabel("Reset Crop")
                        .accessibilityIdentifier("resetCropButton")
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
                .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.crop != .identity)

                Spacer(minLength: 8)

                exportControl

                if store.shouldShowSaveButton {
                    Button {
                        Task { await store.saveToGallery() }
                    } label: {
                        SaveActionLabel(didJustSave: store.showsSavedConfirmation, reduceMotion: reduceMotion)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 30)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut("s", modifiers: .command)
                    .accessibilityIdentifier("saveToGalleryButton")
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.92)))
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.shouldShowSaveButton)
        }
        .frame(maxWidth: 460)
    }

    @ViewBuilder
    private var exportControl: some View {
        #if os(iOS)
        Menu {
            if store.isEditingPost && store.activePostItems.count > 1 {
                Button {
                    Task { await store.exportActivePostToPhotosLibrary() }
                } label: {
                    Label("Save All \(store.activePostItems.count) to Photos", systemImage: "square.stack.3d.up")
                }

                Divider()
            }

            Button {
                Task { await store.exportToPhotosLibrary() }
            } label: {
                Label(store.isEditingPost ? "Save Current to Photos" : "Save to Photos", systemImage: "square.and.arrow.down")
            }

            Button {
                triggerFileExport()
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
            triggerFileExport()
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

private struct ExifFormFields: View {
    @Binding var metadata: PhotoMetadata

    var body: some View {
        Section("Camera") {
            LabeledContent("Device") {
                TextField("Device", text: $metadata.device, prompt: Text("Camera or iPhone"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Lens") {
                TextField("Lens", text: $metadata.lens, prompt: Text("e.g. 35mm"))
                    .labelsHidden()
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
            .labelsHidden()
        }

        Section("Exposure") {
            LabeledContent("Aperture") {
                TextField("Aperture", text: $metadata.aperture, prompt: Text("e.g. ƒ/2.0"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Shutter") {
                TextField("Shutter", text: $metadata.shutterSpeed, prompt: Text("e.g. 1/1250s"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("ISO") {
                TextField("ISO", text: $metadata.iso, prompt: Text("e.g. ISO 100"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

private struct ExifInspectorView: View {
    @Bindable var store: PhotatoStore
    let reduceMotion: Bool
    let onExportCurrentFile: () -> Void
    let onExportPostFolder: () -> Void

    var body: some View {
        Form {
            if store.isEditingPost, let postID = store.activePostID {
                Section("Post") {
                    LabeledContent("Name") {
                        TextField(
                            "Post Name",
                            text: Binding(
                                get: { store.activePostName },
                                set: { store.renamePost(id: postID, name: $0) }
                            ),
                            prompt: Text("Untitled Post")
                        )
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                    }
                }
            }

            ExifFormFields(metadata: $store.metadata)

            #if os(macOS)
            Section("Crop") {
                LabeledContent("Zoom") {
                    Text(String(format: "%.2f×", store.crop.zoom))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $store.crop.zoom, in: CropState.minZoom...CropState.maxZoom)
                    .accessibilityLabel("Crop Zoom")

                if store.crop != .identity {
                    Button {
                        withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                            store.resetCrop()
                        }
                    } label: {
                        Label("Reset Crop", systemImage: "arrow.counterclockwise")
                    }
                    .keyboardShortcut("0", modifiers: .command)
                    .accessibilityIdentifier("resetCropButton")
                }
            }
            #else
            if store.crop != .identity {
                Section("Crop") {
                    Button {
                        withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                            store.resetCrop()
                        }
                    } label: {
                        Label("Reset Crop", systemImage: "arrow.counterclockwise")
                    }
                    .keyboardShortcut("0", modifiers: .command)
                    .accessibilityIdentifier("resetCropButton")
                }
            }
            #endif
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            sidebarActionFooter
        }
    }

    private var sidebarActionFooter: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                #if os(iOS)
                Menu {
                    if store.isEditingPost && store.activePostItems.count > 1 {
                        Button {
                            Task { await store.exportActivePostToPhotosLibrary() }
                        } label: {
                            Label("Save All \(store.activePostItems.count) to Photos", systemImage: "square.stack.3d.up")
                        }

                        Divider()
                    }

                    Button {
                        Task { await store.exportToPhotosLibrary() }
                    } label: {
                        Label(store.isEditingPost ? "Save Current to Photos" : "Save to Photos", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        onExportCurrentFile()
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
                if store.isEditingPost && store.activePostItems.count > 1 {
                    Menu {
                        Button {
                            onExportPostFolder()
                        } label: {
                            Label("Export All \(store.activePostItems.count) to Folder…", systemImage: "folder.badge.plus")
                        }

                        Button {
                            onExportCurrentFile()
                        } label: {
                            Label("Export Current JPEG…", systemImage: "square.and.arrow.up")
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
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .tint(.primary)
                    .fixedSize()
                    .accessibilityLabel("Export Post")
                    .accessibilityIdentifier("exportButton")
                } else {
                    Button {
                        onExportCurrentFile()
                    } label: {
                        Group {
                            if store.isExporting {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .medium))
                            }
                        }
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .contentShape(Circle())
                        .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("e", modifiers: .command)
                    .accessibilityLabel("Export 1080 by 1440 JPEG")
                    .accessibilityIdentifier("exportButton")
                }
                #endif

                if store.shouldShowSaveButton {
                    #if os(macOS)
                    Button {
                        Task { await store.saveToGallery() }
                    } label: {
                        SaveActionLabel(didJustSave: store.showsSavedConfirmation, reduceMotion: reduceMotion)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .contentShape(Capsule())
                            .glassEffect(.regular.tint(.accentColor).interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("s", modifiers: .command)
                    .accessibilityIdentifier("saveToGalleryButton")
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.92)))
                    #else
                    Button {
                        Task { await store.saveToGallery() }
                    } label: {
                        SaveActionLabel(didJustSave: store.showsSavedConfirmation, reduceMotion: reduceMotion)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                    }
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .keyboardShortcut("s", modifiers: .command)
                    .accessibilityIdentifier("saveToGalleryButton")
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.92)))
                    #endif
                } else {
                    Spacer(minLength: 0)
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.shouldShowSaveButton)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }
}

private struct SaveActionLabel: View {
    let didJustSave: Bool
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            Text("Save")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .opacity(didJustSave ? 0 : 1)
                .scaleEffect(didJustSave && !reduceMotion ? 0.88 : 1)

            HStack(spacing: 5) {
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.bold))
                Text("Saved")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .opacity(didJustSave ? 1 : 0)
            .scaleEffect(didJustSave || reduceMotion ? 1 : 0.88)
        }
        .fixedSize(horizontal: true, vertical: false)
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: didJustSave)
    }
}

private struct ExifEditorSheet: View {
    @Binding var metadata: PhotoMetadata
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ExifFormFields(metadata: $metadata)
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

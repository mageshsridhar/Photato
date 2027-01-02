import PhotatoCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private enum PendingGalleryDelete: Identifiable {
    case single(FramedPhoto)
    case post(PhotoPost, Int)
    case selection(entryIDs: [UUID], photoCount: Int)

    var id: String {
        switch self {
        case .single(let item): "single-\(item.id.uuidString)"
        case .post(let post, _): "post-\(post.id.uuidString)"
        case .selection(let ids, _): "selection-\(ids.count)"
        }
    }

    var title: String {
        switch self {
        case .single:
            return "Delete Photo?"
        case .post(let post, _):
            let display = post.name.isEmpty ? "Untitled Post" : post.name
            return "Delete “\(display)”?"
        case .selection(_, let photoCount):
            return photoCount == 1 ? "Delete 1 Photo?" : "Delete \(photoCount) Photos?"
        }
    }

    var message: String {
        switch self {
        case .single:
            return "This removes the photo from your Photato gallery. Your original in Photos is untouched."
        case .post(_, let count):
            return "This removes this post and its \(count) \(count == 1 ? "photo" : "photos") from your Photato gallery. Your originals in Photos are untouched."
        case .selection(_, let count):
            return "This removes \(count == 1 ? "this photo" : "these \(count) photos") from your Photato gallery. Your originals in Photos are untouched."
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .post: "Delete Post"
        case .single, .selection: "Delete"
        }
    }
}

struct GalleryView: View {
    @Bindable var store: PhotatoStore
    let heroNamespace: Namespace.ID
    var onOpenSinglePhoto: (Data) -> Void
    var onOpenPostBatch: ([Data], String) -> Void
    var onSelectItem: (FramedPhoto) -> Void
    var onSelectPost: (PhotoPost) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isShowingFileImporter = false
    @State private var isShowingSyncSheet = false
    @State private var emptyStackSettled = false
    @State private var isHoveringEmptyStack = false

    // Post creation & naming state
    @State private var pendingImportData: [Data] = []
    @State private var pendingGroupPhotoIDs: [UUID] = []
    @State private var isShowingNewPostAlert = false
    @State private var draftPostName = ""

    // Post rename state
    @State private var renamingPost: PhotoPost?
    @State private var renameText = ""

    // Multi-selection mode (group into post OR batch delete)
    @State private var isSelecting = false
    @State private var selectedEntryIDs: [UUID] = []

    // Mandatory delete confirmation state
    @State private var pendingDelete: PendingGalleryDelete?

    private let columns = [
        GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 18)
    ]

    private var isGalleryEmpty: Bool {
        store.hasCompletedInitialLoad && store.galleryEntries.isEmpty
    }

    private var isGalleryLoading: Bool {
        store.isInitialGalleryLoading
    }

    private var galleryDisplayState: Int {
        if isGalleryLoading { return 0 }
        if isGalleryEmpty { return 1 }
        return 2
    }

    private var galleryEntryIDs: [UUID] {
        store.galleryEntries.map(\.id)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            galleryBackground

            if isGalleryLoading {
                loadingGallery
                    .transition(.opacity)
                    .zIndex(0)
            } else if isGalleryEmpty {
                emptyGallery
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.94)))
                    .zIndex(0)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(store.galleryEntries) { entry in
                            entryTile(entry)
                                .transition(
                                    .asymmetric(
                                        insertion: .opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.92)),
                                        removal: .opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.86))
                                    )
                                )
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, isSelecting ? 88 : 32)
                    .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: galleryEntryIDs)
                }
                .refreshable {
                    await store.syncNow()
                }
                .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.97)))
                .zIndex(1)
            }

            if isSelecting {
                selectionActionBar
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .move(edge: .bottom)))
                    .zIndex(2)
            }

            if let status = store.statusMessage, !isSelecting {
                Text(status)
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 18)
                    .transition(.opacity.combined(with: reduceMotion ? .identity : .move(edge: .bottom)))
                    .zIndex(2)
            }

            if store.isImportingBatch {
                ImportProgressOverlay(
                    message: store.importProgressMessage ?? "Importing photos…",
                    fraction: store.importProgressFraction
                )
                .transition(.opacity)
                .zIndex(3)
            }
        }
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: galleryDisplayState)
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: isSelecting)
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.statusMessage)
        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: store.isImportingBatch)
        #if os(iOS)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        #else
        .navigationTitle("Photato")
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Text("Photato")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            #endif

            ToolbarItemGroup(placement: .primaryAction) {
                if !isSelecting {
                    Button {
                        isShowingSyncSheet = true
                    } label: {
                        Image(systemName: store.isSyncEnabled ? "checkmark.icloud" : "icloud")
                            .contentTransition(.symbolEffect(.replace))
                            #if os(iOS)
                            .padding(.horizontal, 4)
                            #endif
                    }
                    .accessibilityLabel(store.isSyncEnabled ? "iCloud Drive Sync Connected" : "Set Up iCloud Drive Sync")
                    .accessibilityIdentifier("syncFolderButton")
                }

                if !store.galleryEntries.isEmpty {
                    if isSelecting {
                        Button {
                            exitSelectionMode()
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .accessibilityLabel("Done Selecting")
                        .accessibilityIdentifier("doneSelectingButton")
                    } else {
                        Button {
                            isSelecting = true
                            selectedEntryIDs = []
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .accessibilityLabel("Select Photos")
                        .accessibilityIdentifier("selectGalleryButton")

                        #if os(macOS)
                        Button {
                            isShowingFileImporter = true
                        } label: {
                            Label("Open Files", systemImage: "folder")
                        }
                        .keyboardShortcut("o", modifiers: .command)
                        #endif

                        PhotosPicker(
                            selection: $pickerItems,
                            maxSelectionCount: 20,
                            selectionBehavior: .ordered,
                            matching: .images,
                            photoLibrary: .shared()
                        ) {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("Add Photos")
                        .accessibilityIdentifier("galleryAddPhotoButton")
                    }
                }
            }
        }
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let captured = newItems
            pickerItems = []
            Task {
                store.updateImportProgress(completed: 0, total: captured.count, verb: "Loading")
                var loaded: [Data] = []
                for (idx, item) in captured.enumerated() {
                    store.updateImportProgress(completed: idx, total: captured.count, verb: "Loading")
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        loaded.append(data)
                    }
                }
                store.finishImportProgress()
                handleImportedData(loaded)
            }
        }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                Task {
                    store.updateImportProgress(completed: 0, total: urls.count, verb: "Loading")
                    let loaded = store.readDataFromURLs(urls)
                    store.finishImportProgress()
                    handleImportedData(loaded)
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            Task {
                store.updateImportProgress(completed: 0, total: urls.count, verb: "Loading")
                let loaded = store.readDataFromURLs(urls)
                store.finishImportProgress()
                handleImportedData(loaded)
            }
            return true
        }
        .alert("Name Your Post", isPresented: $isShowingNewPostAlert) {
            TextField("e.g. Coastal Dusk", text: $draftPostName)
            Button("Create") {
                commitPendingPostCreation()
            }
            Button("Cancel", role: .cancel) {
                pendingImportData = []
                pendingGroupPhotoIDs = []
                draftPostName = ""
            }
        } message: {
            let count = pendingImportData.isEmpty ? pendingGroupPhotoIDs.count : pendingImportData.count
            Text(count == 1
                 ? "Give this post a name in your gallery."
                 : "Group these \(count) photos into a post in your gallery.")
        }
        .alert("Rename Post", isPresented: Binding(
            get: { renamingPost != nil },
            set: { if !$0 { renamingPost = nil } }
        )) {
            TextField("Post name", text: $renameText)
            Button("Save") {
                if let post = renamingPost {
                    store.renamePost(id: post.id, name: renameText)
                }
                renamingPost = nil
            }
            Button("Cancel", role: .cancel) {
                renamingPost = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    if store.isSyncEnabled {
                        await store.syncNow()
                    }
                    if store.schedulerAccount != nil {
                        await store.refreshScheduledPosts()
                    }
                }
            }
        }
        .navigationDestination(isPresented: $isShowingSyncSheet) {
            SyncAndPublishingView(store: store)
        }
        .confirmationDialog(
            pendingDelete?.title ?? "Delete?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingDelete {
                Button(target.confirmButtonTitle, role: .destructive) {
                    executeDelete(target)
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingDelete = nil
                }
            }
        } message: {
            if let target = pendingDelete {
                Text(target.message)
            }
        }
    }

    private func executeDelete(_ target: PendingGalleryDelete) {
        withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true)) {
            switch target {
            case .single(let item):
                store.deleteItem(item)
            case .post(let post, _):
                store.deletePost(post)
            case .selection(let entryIDs, _):
                store.deleteEntries(ids: entryIDs)
                exitSelectionMode()
            }
        }
    }

    private func handleImportedData(_ dataList: [Data]) {
        guard !dataList.isEmpty else { return }
        if dataList.count == 1, let first = dataList.first {
            onOpenSinglePhoto(first)
        } else {
            pendingImportData = dataList
            pendingGroupPhotoIDs = []
            draftPostName = ""
            isShowingNewPostAlert = true
        }
    }

    private func commitPendingPostCreation() {
        let name = draftPostName
        draftPostName = ""

        if !pendingImportData.isEmpty {
            let batch = pendingImportData
            pendingImportData = []
            onOpenPostBatch(batch, name)
        } else if !pendingGroupPhotoIDs.isEmpty {
            let ids = pendingGroupPhotoIDs
            pendingGroupPhotoIDs = []
            exitSelectionMode()
            let createdPost = withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true)) {
                store.createPostFromSelection(name: name, photoIDs: ids)
            }
            if let post = createdPost {
                onSelectPost(post)
            }
        }
    }

    private func exitSelectionMode() {
        isSelecting = false
        selectedEntryIDs = []
    }

    private func toggleSelection(for id: UUID) {
        if let idx = selectedEntryIDs.firstIndex(of: id) {
            selectedEntryIDs.remove(at: idx)
        } else {
            selectedEntryIDs.append(id)
        }
    }

    private var selectedPhotoCount: Int {
        store.expandedPhotoIDs(forEntryIDs: selectedEntryIDs).count
    }

    private var canGroupSelection: Bool {
        guard !selectedEntryIDs.isEmpty else { return false }
        if selectedEntryIDs.count == 1,
           let onlyID = selectedEntryIDs.first,
           store.posts.contains(where: { $0.id == onlyID }) {
            return false
        }
        return true
    }

    private var allSelectedArePosted: Bool {
        guard !selectedEntryIDs.isEmpty else { return false }
        return selectedEntryIDs.allSatisfy { id in
            if store.posts.contains(where: { $0.id == id }) {
                return store.isPosted(postID: id)
            }
            return store.isPosted(photoID: id)
        }
    }

    private var selectionActionBar: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 10) {
                Button(role: .destructive) {
                    pendingDelete = .selection(entryIDs: selectedEntryIDs, photoCount: selectedPhotoCount)
                } label: {
                    Label(
                        selectedPhotoCount > 0 ? "Delete (\(selectedPhotoCount))" : "Delete",
                        systemImage: "trash"
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(selectedEntryIDs.isEmpty ? Color.secondary : Color.red)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 42)
                    .contentShape(Capsule())
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                .buttonStyle(.plain)
                .disabled(selectedEntryIDs.isEmpty)
                .accessibilityIdentifier("batchDeleteButton")

                if !selectedEntryIDs.isEmpty {
                    let targetPosted = !allSelectedArePosted
                    Button {
                        let ids = selectedEntryIDs
                        withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                            store.setEntriesPosted(targetPosted, ids: ids)
                            exitSelectionMode()
                        }
                    } label: {
                        Label(
                            targetPosted ? "Posted" : "Unmark",
                            systemImage: targetPosted ? "checkmark.circle" : "checkmark.circle.badge.xmark"
                        )
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 42)
                        .contentShape(Capsule())
                        .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(targetPosted ? "Mark Selected as Posted" : "Unmark Selected as Posted")
                    .accessibilityIdentifier("batchMarkPostedButton")
                    .transition(.opacity)
                }

                Spacer(minLength: 4)

                if canGroupSelection {
                    Button {
                        pendingImportData = []
                        pendingGroupPhotoIDs = store.expandedPhotoIDs(forEntryIDs: selectedEntryIDs)
                        draftPostName = ""
                        isShowingNewPostAlert = true
                    } label: {
                        Label("Group", systemImage: "square.stack")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 42)
                            .contentShape(Capsule())
                            .glassEffect(.regular.tint(.accentColor).interactive(), in: .capsule)
                            .glassEffectTransition(.materialize)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Group into Post")
                    .accessibilityIdentifier("confirmGroupIntoPostButton")
                    .transition(.opacity)
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: canGroupSelection)
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: selectedEntryIDs.isEmpty)
        }
        .frame(maxWidth: 460)
    }

    private var galleryBackground: some View {
        ZStack {
            (colorScheme == .dark ? Color(white: 0.055) : Color(red: 0.968, green: 0.965, blue: 0.958))

            RadialGradient(
                colors: [
                    Color(red: 0.84, green: 0.72, blue: 0.60).opacity(colorScheme == .dark ? 0.16 : 0.22),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.42),
                startRadius: 20,
                endRadius: 340
            )
            .opacity(isGalleryEmpty ? 1 : 0)
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: galleryDisplayState)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func entryTile(_ entry: GalleryEntry) -> some View {
        switch entry {
        case .post(let post, let photos):
            postTile(post: post, photos: photos)
        case .single(let item):
            singlePrintTile(item)
        }
    }

    @ViewBuilder
    private func postTile(post: PhotoPost, photos: [FramedPhoto]) -> some View {
        let selectionOrder = selectedEntryIDs.firstIndex(of: post.id).map { $0 + 1 }
        let isPosted = store.isPosted(postID: post.id)
        let scheduledAt = store.scheduledDate(forPostID: post.id)

        let card = Button {
            if isSelecting {
                toggleSelection(for: post.id)
            } else {
                onSelectPost(post)
            }
        } label: {
            ZStack(alignment: .topLeading) {
                GalleryPostStackCard(
                    post: post,
                    photos: photos,
                    galleryStore: store.galleryStore,
                    isPosted: isPosted,
                    scheduledAt: scheduledAt,
                    reduceMotion: reduceMotion
                )

                if isSelecting {
                    selectionBadge(order: selectionOrder)
                        .padding(10)
                        .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.75)))
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: isSelecting)
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: selectionOrder)
        }
        .buttonStyle(TactilePrintButtonStyle(reduceMotion: reduceMotion))
        .contextMenu {
            Button {
                onSelectPost(post)
            } label: {
                Label("Open Post", systemImage: "square.stack")
            }

            Button {
                renamingPost = post
                renameText = post.name
            } label: {
                Label("Rename Post", systemImage: "pencil")
            }

            Button {
                withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true)) {
                    store.ungroupPost(post)
                }
            } label: {
                Label("Ungroup Photos", systemImage: "rectangle.grid.2x2")
            }

            Button {
                withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                    store.setPosted(!isPosted, for: post)
                }
            } label: {
                Label(
                    isPosted ? "Unmark as Posted" : "Mark as Posted",
                    systemImage: isPosted ? "checkmark.circle.badge.xmark" : "checkmark.circle"
                )
            }

            Divider()

            Button(role: .destructive) {
                pendingDelete = .post(post, photos.count)
            } label: {
                Label("Delete Post", systemImage: "trash")
            }
        }
        .accessibilityLabel("\(post.name), post with \(photos.count) \(photos.count == 1 ? "photo" : "photos")")
        .accessibilityHint(isSelecting ? "Selects this post." : "Opens this post in the editor.")

        #if os(iOS)
        card.matchedTransitionSource(id: post.id, in: heroNamespace)
        #else
        card
        #endif
    }

    @ViewBuilder
    private func singlePrintTile(_ item: FramedPhoto) -> some View {
        let selectionOrder = selectedEntryIDs.firstIndex(of: item.id).map { $0 + 1 }
        let isPosted = store.isPosted(photoID: item.id)
        let scheduledAt = store.scheduledDate(forPhotoID: item.id)

        let button = Button {
            if isSelecting {
                toggleSelection(for: item.id)
            } else {
                onSelectItem(item)
            }
        } label: {
            ZStack(alignment: .topLeading) {
                GalleryPrintCard(
                    url: store.galleryStore.thumbnailURL(for: item),
                    cacheKey: "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)",
                    isPosted: isPosted,
                    scheduledAt: scheduledAt
                )

                if isSelecting {
                    selectionBadge(order: selectionOrder)
                        .padding(10)
                        .transition(.opacity.combined(with: reduceMotion ? .identity : .scale(scale: 0.75)))
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: isSelecting)
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: selectionOrder)
        }
        .buttonStyle(TactilePrintButtonStyle(reduceMotion: reduceMotion))
        .contextMenu {
            Button {
                onSelectItem(item)
            } label: {
                Label("Edit", systemImage: "slider.horizontal.3")
            }

            Button {
                pendingImportData = []
                pendingGroupPhotoIDs = [item.id]
                draftPostName = ""
                isShowingNewPostAlert = true
            } label: {
                Label("Create Post…", systemImage: "square.stack")
            }

            Button {
                withAnimation(PhotatoMotion.spring(reduceMotion: reduceMotion)) {
                    store.setPosted(!isPosted, for: item)
                }
            } label: {
                Label(
                    isPosted ? "Unmark as Posted" : "Mark as Posted",
                    systemImage: isPosted ? "checkmark.circle.badge.xmark" : "checkmark.circle"
                )
            }

            Button(role: .destructive) {
                pendingDelete = .single(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityLabel(tileAccessibilityLabel(item))
        .accessibilityHint(isSelecting ? "Selects this photo." : "Opens this photograph in the editor.")

        #if os(iOS)
        button.matchedTransitionSource(id: item.id, in: heroNamespace)
        #else
        button
        #endif
    }

    private func selectionBadge(order: Int?) -> some View {
        ZStack {
            Circle()
                .fill(order != nil ? Color.accentColor : Color.black.opacity(0.35))
                .frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))

            if let order {
                Text("\(order)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
    }

    /// Calm initial loading state shown while iCloud Drive finishes reading the gallery on launch.
    private var loadingGallery: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.regular)

            Text(store.isSyncEnabled ? "Loading \(store.syncFolderName ?? "iCloud") gallery…" : "Loading gallery…")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Loading gallery")
    }

    /// Snapseed-inspired cascading print stack + Polaroid-inspired interactive hero mat empty state.
    private var emptyGallery: some View {
        VStack(spacing: 24) {
            PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: 20,
                selectionBehavior: .ordered,
                matching: .images,
                photoLibrary: .shared()
            ) {
                ZStack {
                    DecorativeMiniMat(
                        topColor: Color(red: 0.18, green: 0.29, blue: 0.25),
                        midColor: Color(red: 0.34, green: 0.49, blue: 0.42),
                        bottomColor: Color(red: 0.11, green: 0.18, blue: 0.15)
                    )
                    .rotationEffect(.degrees(emptyStackSettled ? (isHoveringEmptyStack ? -11 : -7.5) : 0))
                    .offset(
                        x: emptyStackSettled ? (isHoveringEmptyStack ? -36 : -22) : 0,
                        y: emptyStackSettled ? 8 : -26
                    )
                    .scaleEffect(emptyStackSettled ? 0.92 : 0.86)
                    .opacity(emptyStackSettled ? 0.92 : 0)
                    .animation(
                        reduceMotion ? .easeOut(duration: PhotatoMotion.quick) : .snappy(duration: PhotatoMotion.expressive, extraBounce: 0).delay(0.06),
                        value: emptyStackSettled
                    )

                    DecorativeMiniMat(
                        topColor: Color(red: 0.16, green: 0.24, blue: 0.32),
                        midColor: Color(red: 0.86, green: 0.66, blue: 0.49),
                        bottomColor: Color(red: 0.12, green: 0.17, blue: 0.23)
                    )
                    .rotationEffect(.degrees(emptyStackSettled ? (isHoveringEmptyStack ? 10.5 : 6.5) : 0))
                    .offset(
                        x: emptyStackSettled ? (isHoveringEmptyStack ? 36 : 22) : 0,
                        y: emptyStackSettled ? 10 : -22
                    )
                    .scaleEffect(emptyStackSettled ? 0.93 : 0.86)
                    .opacity(emptyStackSettled ? 0.95 : 0)
                    .animation(
                        reduceMotion ? .easeOut(duration: PhotatoMotion.quick) : .snappy(duration: PhotatoMotion.expressive, extraBounce: 0).delay(0.12),
                        value: emptyStackSettled
                    )

                    interactiveHeroMat
                        .rotationEffect(.degrees(emptyStackSettled ? (isHoveringEmptyStack ? 0 : -1.2) : 0))
                        .offset(y: emptyStackSettled ? (isHoveringEmptyStack ? -6 : 0) : -14)
                        .scaleEffect(isHoveringEmptyStack ? 1.02 : 1.0)
                        .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: emptyStackSettled)
                }
                .frame(width: 224, height: 298)
                .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: isHoveringEmptyStack)
            }
            .buttonStyle(TactilePrintButtonStyle(reduceMotion: reduceMotion))
            .onHover { hovering in
                isHoveringEmptyStack = hovering
            }
            .accessibilityLabel("Choose Photos")
            .accessibilityHint("Select one or multiple photographs to frame or group into a post.")
            .accessibilityIdentifier("emptyChoosePhotoButton")

            VStack(spacing: 12) {
                Text("Pick one photo or select multiple to create a post.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)

                #if os(macOS)
                Button {
                    isShowingFileImporter = true
                } label: {
                    Label("Open Files", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                #endif
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            emptyStackSettled = false
            try? await Task.sleep(for: .milliseconds(60))
            if !Task.isCancelled {
                emptyStackSettled = true
            }
        }
        .onDisappear {
            emptyStackSettled = false
            isHoveringEmptyStack = false
        }
    }

    private var interactiveHeroMat: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.93, green: 0.92, blue: 0.90),
                                Color(red: 0.87, green: 0.86, blue: 0.83)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(
                        Color.black.opacity(0.14),
                        style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                    )

                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color(white: 0.09))
                            .frame(width: 48, height: 48)
                            .shadow(color: .black.opacity(0.20), radius: 10, y: 4)

                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.white)
                    }

                    Text("Choose Photos")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(white: 0.14))
                }
            }
            .padding(.top, 9)
            .padding(.horizontal, 9)

            HStack {
                HStack(spacing: 6) {
                    Capsule().fill(Color(white: 0.12)).frame(width: 46, height: 4)
                    Capsule().fill(Color(white: 0.65)).frame(width: 24, height: 4)
                }
                Spacer()
                HStack(spacing: 5) {
                    Capsule().fill(Color(white: 0.65)).frame(width: 18, height: 4)
                    Capsule().fill(Color(white: 0.65)).frame(width: 22, height: 4)
                    Capsule().fill(Color(white: 0.65)).frame(width: 18, height: 4)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 16, y: 9)
        }
    }

    private func tileAccessibilityLabel(_ item: FramedPhoto) -> String {
        let parts = [item.metadata.device, item.metadata.lens]
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Framed photograph" : parts.joined(separator: ", ")
    }
}

/// Fanned white-mat stack card representing a user-named Post group in the Gallery (Option A).
private struct GalleryPostStackCard: View {
    let post: PhotoPost
    let photos: [FramedPhoto]
    let galleryStore: GalleryStore
    let isPosted: Bool
    let scheduledAt: Date?
    let reduceMotion: Bool

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if photos.count >= 3 {
                    let third = photos[2]
                    ThumbnailImageView(
                        url: galleryStore.thumbnailURL(for: third),
                        cacheKey: "\(third.id.uuidString)-\(third.updatedAt.timeIntervalSince1970)",
                        showsSpinner: false
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .background {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
                    }
                    .scaleEffect(0.93)
                    .rotationEffect(.degrees(isHovering ? -7.5 : -4.5))
                    .offset(x: isHovering ? -8 : -4, y: 2)
                }

                if photos.count >= 2 {
                    let second = photos[1]
                    ThumbnailImageView(
                        url: galleryStore.thumbnailURL(for: second),
                        cacheKey: "\(second.id.uuidString)-\(second.updatedAt.timeIntervalSince1970)",
                        showsSpinner: false
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .background {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                    }
                    .scaleEffect(0.95)
                    .rotationEffect(.degrees(isHovering ? 8 : 5))
                    .offset(x: isHovering ? 8 : 4, y: 1)
                }

                if let cover = photos.first {
                    GalleryPrintCard(
                        url: galleryStore.thumbnailURL(for: cover),
                        cacheKey: "\(cover.id.uuidString)-\(cover.updatedAt.timeIntervalSince1970)",
                        isPosted: isPosted,
                        scheduledAt: scheduledAt
                    )
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.on.square")
                                .font(.system(size: 10, weight: .semibold))
                            Text("\(photos.count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(10)
                    }
                }
            }
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: isHovering)
            .onHover { hovering in
                isHovering = hovering
            }

            Text(post.name.isEmpty ? "Untitled Post" : post.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 2)
        }
    }
}

/// Decorative white-matted print card used behind the interactive hero mat on the empty state.
private struct DecorativeMiniMat: View {
    let topColor: Color
    let midColor: Color
    let bottomColor: Color

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [topColor, midColor, bottomColor],
                startPoint: .top,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .padding(.top, 9)
            .padding(.horizontal, 9)

            HStack {
                Capsule().fill(Color(white: 0.72)).frame(width: 40, height: 4)
                Spacer()
                Capsule().fill(Color(white: 0.78)).frame(width: 48, height: 4)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .background {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 7)
        }
        .accessibilityHidden(true)
    }
}

/// White-matted print tile with zero-blur radial ambient glow and hardware solid-rect shadow.
private struct GalleryPrintCard: View {
    let url: URL
    let cacheKey: String
    let isPosted: Bool
    let scheduledAt: Date?

    @State private var aura: PhotoAuraPalette
    @Environment(\.colorScheme) private var colorScheme

    init(url: URL, cacheKey: String, isPosted: Bool = false, scheduledAt: Date? = nil) {
        self.url = url
        self.cacheKey = cacheKey
        self.isPosted = isPosted
        self.scheduledAt = scheduledAt
        _aura = State(initialValue: ThumbnailCache.shared.aura(forKey: cacheKey) ?? .neutralWarm)
    }

    private func compactScheduleLabel(for date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    var body: some View {
        let activeAura = ThumbnailCache.shared.aura(forKey: cacheKey) ?? aura

        ZStack {
            // Soft radial ambient glow (zero off-screen Gaussian blur pass)
            RadialGradient(
                colors: [
                    activeAura.primary.swiftUIColor.opacity(colorScheme == .dark ? 0.30 : 0.34),
                    activeAura.secondary.swiftUIColor.opacity(colorScheme == .dark ? 0.14 : 0.16),
                    .clear
                ],
                center: .center,
                startRadius: 12,
                endRadius: 120
            )
            .padding(-10)
            .offset(y: 6)
            .allowsHitTesting(false)

            ThumbnailImageView(url: url, cacheKey: cacheKey)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .background {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.14), radius: 9, y: 4)
                }
                .overlay(alignment: .bottomTrailing) {
                    if let scheduledAt {
                        HStack(spacing: 3.5) {
                            Image(systemName: "clock.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(compactScheduleLabel(for: scheduledAt))
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(.black.opacity(0.72), in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
                        }
                        .padding(.trailing, 8)
                        .padding(.bottom, 22)
                        .accessibilityLabel("Scheduled for \(scheduledAt.formatted(date: .abbreviated, time: .shortened))")
                    } else if isPosted {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                            Text("Posted")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(.black.opacity(0.66), in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
                        }
                        .padding(.trailing, 8)
                        .padding(.bottom, 22)
                        .accessibilityLabel("Posted to Instagram")
                    }
                }
        }
        .task(id: cacheKey) {
            if let cached = ThumbnailCache.shared.aura(forKey: cacheKey) {
                if aura != cached { aura = cached }
                return
            }
            let loaded = await ThumbnailCache.load(url: url, cacheKey: cacheKey)
            if let extracted = loaded.aura {
                aura = extracted
            }
        }
    }
}

/// Physical spring press feedback for white-matted prints.
private struct TactilePrintButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? (reduceMotion ? 0.99 : 0.965) : 1.0)
            .animation(PhotatoMotion.spring(reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// Clean native pushed view to connect, sync, or disconnect iCloud Drive and manage Instagram publishing.
private struct SyncAndPublishingView: View {
    @Bindable var store: PhotatoStore
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingFolderPicker = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: store.isSyncEnabled ? "checkmark.icloud.fill" : "icloud")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.title2)
                        .foregroundStyle(store.isSyncEnabled ? Color.accentColor : .secondary)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.isSyncEnabled ? (store.syncFolderName ?? "iCloud Drive") : "Local Only")
                            .font(.headline)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if store.isSyncing {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Pick the same folder inside iCloud Drive (for example, iCloud Drive / Photato) on your iPhone, iPad, and Mac. Existing local photos copy in automatically.")
            }

            Section {
                Button {
                    isShowingFolderPicker = true
                } label: {
                    Label(
                        store.isSyncEnabled ? "Change Sync Folder…" : "Choose iCloud Drive Folder…",
                        systemImage: "folder"
                    )
                }
                .disabled(store.isSyncing)
                .accessibilityIdentifier("chooseSyncFolderButton")

                if store.isSyncEnabled {
                    Button {
                        Task { await store.syncNow() }
                    } label: {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(store.isSyncing)
                    .accessibilityIdentifier("syncNowButton")
                }
            }

            if store.isSyncEnabled {
                Section {
                    Button(role: .destructive) {
                        Task {
                            await store.disconnectSyncFolder()
                            dismiss()
                        }
                    } label: {
                        Label("Disconnect Sync Folder", systemImage: "icloud.slash")
                    }
                    .disabled(store.isSyncing)
                    .accessibilityIdentifier("disconnectSyncButton")
                } footer: {
                    Text("Disconnecting switches back to local storage on this device without deleting anything from iCloud Drive.")
                }
            }

            Section("Instagram Direct Publishing") {
                NavigationLink {
                    InstagramSettingsView(store: store)
                } label: {
                    HStack {
                        Label(
                            store.isInstagramReady
                                ? "@\(store.instagramAccount?.username ?? "instagram")"
                                : "Connect Instagram & Backblaze B2…",
                            systemImage: store.isInstagramReady ? "checkmark.circle.fill" : "paperplane"
                        )
                        Spacer()
                        Text(store.isInstagramReady ? "Ready" : "Set Up")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("openInstagramSettingsFromSyncSheet")
            }
        }
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Sync & Publishing")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .fileImporter(
            isPresented: $isShowingFolderPicker,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let folderURL = urls.first {
                Task {
                    await store.connectSyncFolder(url: folderURL)
                }
            }
        }
    }

    private var statusSubtitle: String {
        if store.isSyncing {
            return "Syncing gallery…"
        }
        if store.isSyncEnabled {
            if let lastSyncedAt = store.lastSyncedAt {
                return "Last checked \(lastSyncedAt.formatted(date: .omitted, time: .shortened))"
            }
            return "Syncing across your devices"
        }
        return "Photos are stored only on this device"
    }
}

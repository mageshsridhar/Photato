import PhotatoCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct GalleryView: View {
    @Bindable var store: PhotatoStore
    let heroNamespace: Namespace.ID
    var onOpenNewPhoto: (Data) -> Void
    var onOpenNewPhotoURL: (URL) -> Void
    var onSelectItem: (FramedPhoto) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pickerItem: PhotosPickerItem?
    @State private var isShowingFileImporter = false
    @State private var emptyStackSettled = false
    @State private var isHoveringEmptyStack = false

    private let columns = [
        GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 18)
    ]

    var body: some View {
        ZStack {
            galleryBackground

            if store.items.isEmpty {
                emptyGallery
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(store.items) { item in
                            printTile(item)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
            }
        }
        .navigationTitle("Photato")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                #if os(macOS)
                Button {
                    isShowingFileImporter = true
                } label: {
                    Label("Open File", systemImage: "folder")
                }
                .keyboardShortcut("o", modifiers: .command)
                #endif

                PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add Photo")
                .accessibilityIdentifier("galleryAddPhotoButton")
            }
        }
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    onOpenNewPhoto(data)
                }
                pickerItem = nil
            }
        }
        .fileImporter(
            isPresented: $isShowingFileImporter,
            allowedContentTypes: [.image]
        ) { result in
            if case .success(let url) = result {
                onOpenNewPhotoURL(url)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let first = urls.first else { return false }
            onOpenNewPhotoURL(first)
            return true
        }
    }

    private var galleryBackground: some View {
        ZStack {
            (colorScheme == .dark ? Color(white: 0.055) : Color(red: 0.968, green: 0.965, blue: 0.958))

            if store.items.isEmpty {
                RadialGradient(
                    colors: [
                        Color(red: 0.84, green: 0.72, blue: 0.60).opacity(colorScheme == .dark ? 0.16 : 0.22),
                        .clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.42),
                    startRadius: 20,
                    endRadius: 340
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func printTile(_ item: FramedPhoto) -> some View {
        let button = Button {
            onSelectItem(item)
        } label: {
            GalleryPrintCard(
                url: store.galleryStore.thumbnailURL(for: item),
                cacheKey: "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)"
            )
        }
        .buttonStyle(TactilePrintButtonStyle(reduceMotion: reduceMotion))
        .contextMenu {
            Button {
                onSelectItem(item)
            } label: {
                Label("Edit", systemImage: "slider.horizontal.3")
            }

            Button(role: .destructive) {
                store.deleteItem(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .accessibilityLabel(tileAccessibilityLabel(item))
        .accessibilityHint("Opens this photograph in the editor.")

        #if os(iOS)
        button.matchedTransitionSource(id: item.id, in: heroNamespace)
        #else
        button
        #endif
    }

    /// Snapseed-inspired cascading print stack + Polaroid-inspired interactive hero mat empty state.
    private var emptyGallery: some View {
        VStack(spacing: 24) {
            PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                ZStack {
                    // Back-left print card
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

                    // Back-right print card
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

                    // Front interactive hero mat
                    interactiveHeroMat
                        .rotationEffect(.degrees(emptyStackSettled ? (isHoveringEmptyStack ? 0 : -1.2) : 0))
                        .offset(y: emptyStackSettled ? (isHoveringEmptyStack ? -6 : 0) : -14)
                        .scaleEffect(isHoveringEmptyStack ? 1.02 : 1.0)
                }
                .frame(width: 224, height: 298)
                .animation(PhotatoMotion.spring(reduceMotion: reduceMotion, expressive: true), value: isHoveringEmptyStack)
            }
            .buttonStyle(TactilePrintButtonStyle(reduceMotion: reduceMotion))
            .onHover { hovering in
                isHoveringEmptyStack = hovering
            }
            .accessibilityLabel("Choose Photo")
            .accessibilityHint("Select a photograph to place onto a 3 by 4 white mat.")
            .accessibilityIdentifier("emptyChoosePhotoButton")

            VStack(spacing: 12) {
                Text("Drop or pick a photo to frame with EXIF metadata.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)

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
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            emptyStackSettled = true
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

                    Text("Choose Photo")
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
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
    }

    private func tileAccessibilityLabel(_ item: FramedPhoto) -> String {
        let parts = [item.metadata.device, item.metadata.lens]
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Framed photograph" : parts.joined(separator: ", ")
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
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .shadow(color: .black.opacity(0.16), radius: 14, y: 8)
        .accessibilityHidden(true)
    }
}

/// White-matted print tile with soft per-photo ambient glow extracted asynchronously from its thumbnail.
private struct GalleryPrintCard: View {
    let url: URL
    let cacheKey: String

    @State private var aura: PhotoAuraPalette = .neutralWarm
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [aura.primary.swiftUIColor, aura.secondary.swiftUIColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .padding(10)
                .blur(radius: 16)
                .opacity(colorScheme == .dark ? 0.34 : 0.38)
                .offset(y: 6)

            ThumbnailImageView(url: url, cacheKey: cacheKey)
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
        }
        .task(id: cacheKey) {
            let extracted = await Task.detached(priority: .utility) {
                PhotoAuraPalette.extract(fromFileURL: url)
            }.value
            if let extracted {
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

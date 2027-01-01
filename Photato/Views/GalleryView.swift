import PhotatoCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct GalleryView: View {
    @Bindable var store: PhotatoStore
    var onOpenNewPhoto: (Data) -> Void
    var onOpenNewPhotoURL: (URL) -> Void
    var onOpenSample: (SamplePhotoGenerator.Sample) -> Void
    var onSelectItem: (FramedPhoto) -> Void

    @State private var pickerItem: PhotosPickerItem?
    @State private var isShowingFileImporter = false

    private let columns = [
        GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 16)
    ]

    var body: some View {
        Group {
            if store.items.isEmpty {
                emptyGallery
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(store.items) { item in
                            printTile(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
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

    private func printTile(_ item: FramedPhoto) -> some View {
        Button {
            onSelectItem(item)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ThumbnailImageView(
                    url: store.galleryStore.thumbnailURL(for: item),
                    cacheKey: "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)"
                )
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                .shadow(color: .black.opacity(0.07), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.14), radius: 10, y: 5)

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.metadata.device.isEmpty ? "Untitled" : item.metadata.device)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if !item.metadata.lens.isEmpty {
                        Text(item.metadata.lens)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .buttonStyle(.plain)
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
    }

    private var emptyGallery: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.artframe")
                .font(.system(size: 46, weight: .ultraLight))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Frame a Photograph")
                    .font(.title3.weight(.semibold))
                Text("Reads EXIF automatically onto a clean 3:4 Instagram mat.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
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
                Button("Camera Sample") {
                    onOpenSample(.coastalDusk)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("sampleCameraButton")

                Button("iPhone Sample") {
                    onOpenSample(.concreteLight)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("samplePhoneButton")
            }
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tileAccessibilityLabel(_ item: FramedPhoto) -> String {
        let parts = [item.metadata.device, item.metadata.lens]
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Framed photograph" : parts.joined(separator: ", ")
    }
}

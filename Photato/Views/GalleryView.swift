import PhotatoCore
import PhotosUI
import SwiftUI

enum GalleryDisplayMode: String, CaseIterable, Identifiable {
    case prints
    case instagramGrid

    var id: String { rawValue }

    var label: String {
        switch self {
        case .prints: "Gallery"
        case .instagramGrid: "IG 3:4 Grid"
        }
    }
}

struct GalleryView: View {
    @Bindable var store: PhotatoStore
    var onSelectItem: (FramedPhoto) -> Void
    var onDismiss: () -> Void

    @State private var mode: GalleryDisplayMode = .prints
    @State private var pickerItem: PhotosPickerItem?

    private let printsColumns = [
        GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 16)
    ]

    private let igColumns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        Group {
            if store.items.isEmpty {
                emptyGallery
            } else {
                ScrollView {
                    switch mode {
                    case .prints:
                        LazyVGrid(columns: printsColumns, spacing: 20) {
                            ForEach(store.items) { item in
                                printTile(item)
                            }
                        }
                        .padding(16)

                    case .instagramGrid:
                        VStack(spacing: 12) {
                            Text("Instagram 3:4 Profile Preview")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)

                            LazyVGrid(columns: igColumns, spacing: 2) {
                                ForEach(store.items) { item in
                                    igTile(item)
                                }
                            }
                            .frame(maxWidth: 480)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 16)
                    }
                }
            }
        }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done", action: onDismiss)
                    .accessibilityIdentifier("closeGalleryButton")
            }

            ToolbarItem(placement: .principal) {
                Picker("View Mode", selection: $mode) {
                    ForEach(GalleryDisplayMode.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 220)
                .accessibilityIdentifier("galleryModePicker")
            }

            ToolbarItem(placement: .primaryAction) {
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
                    await store.importPhoto(data: data)
                    onDismiss()
                }
                pickerItem = nil
            }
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

    private func igTile(_ item: FramedPhoto) -> some View {
        Button {
            onSelectItem(item)
        } label: {
            ThumbnailImageView(
                url: store.galleryStore.thumbnailURL(for: item),
                cacheKey: "\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)"
            )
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
    }

    private var emptyGallery: some View {
        ContentUnavailableView {
            Label("No Saved Photos", systemImage: "photo.stack")
        } description: {
            Text("Tap Save in the editor to build your non-destructive Photato gallery and preview your Instagram 3:4 grid.")
        } actions: {
            Button("Back to Editor", action: onDismiss)
                .buttonStyle(.borderedProminent)
        }
    }

    private func tileAccessibilityLabel(_ item: FramedPhoto) -> String {
        let parts = [item.metadata.device, item.metadata.lens, item.mat.displayName + " mat"]
            .filter { !$0.isEmpty }
        return parts.joined(separator: ", ")
    }
}

import PhotatoCore
import SwiftUI

enum EditorRoute: Hashable {
    case existing(UUID)
    case newPhoto
}

struct ContentView: View {
    @State private var store = PhotatoStore()
    @State private var activeRoute: EditorRoute?
    @Namespace private var heroNamespace

    var body: some View {
        NavigationStack {
            GalleryView(
                store: store,
                heroNamespace: heroNamespace,
                onOpenNewPhoto: { data in
                    activeRoute = .newPhoto
                    Task { await store.importPhoto(data: data) }
                },
                onOpenNewPhotoURL: { url in
                    activeRoute = .newPhoto
                    Task { await store.importPhoto(from: url) }
                },
                onSelectItem: { item in
                    activeRoute = .existing(item.id)
                    Task { await store.openSavedItem(item) }
                }
            )
            .navigationDestination(item: $activeRoute) { route in
                editorDestination(for: route)
            }
        }
    }

    @ViewBuilder
    private func editorDestination(for route: EditorRoute) -> some View {
        #if os(iOS)
        switch route {
        case .existing(let id):
            EditorView(store: store)
                .navigationTransition(.zoom(sourceID: id, in: heroNamespace))
        case .newPhoto:
            EditorView(store: store)
        }
        #else
        EditorView(store: store)
        #endif
    }
}

#Preview {
    ContentView()
}

import PhotatoCore
import SwiftUI

enum EditorRoute: Identifiable, Hashable {
    case existing(UUID)
    case post(UUID)
    case newPhoto

    var id: String {
        switch self {
        case .existing(let uuid): "existing-\(uuid.uuidString)"
        case .post(let uuid): "post-\(uuid.uuidString)"
        case .newPhoto: "new-photo"
        }
    }
}

enum AppTab: Hashable {
    case gallery
    case insights
}

struct ContentView: View {
    @State private var store = PhotatoStore()
    @State private var selectedTab: AppTab = .gallery
    @State private var activeRoute: EditorRoute?
    @Namespace private var heroNamespace

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Gallery", systemImage: "photo.on.rectangle.angled", value: .gallery) {
                NavigationStack {
                    GalleryView(
                        store: store,
                        heroNamespace: heroNamespace,
                        onOpenSinglePhoto: { data in
                            activeRoute = .newPhoto
                            Task { await store.importPhoto(data: data) }
                        },
                        onOpenPostBatch: { dataList, name in
                            Task {
                                if let post = await store.importBatchIntoNewPost(dataList: dataList, name: name) {
                                    activeRoute = .post(post.id)
                                }
                            }
                        },
                        onSelectItem: { item in
                            activeRoute = .existing(item.id)
                            Task { await store.openSavedItem(item) }
                        },
                        onSelectPost: { post in
                            activeRoute = .post(post.id)
                            Task { await store.openPost(post) }
                        }
                    )
                    #if os(macOS)
                    .navigationDestination(item: $activeRoute) { _ in
                        EditorView(store: store)
                    }
                    #endif
                }
            }

            Tab("Insights", systemImage: "chart.bar", value: .insights) {
                NavigationStack {
                    InsightsView(store: store)
                }
            }
        }
        #if os(iOS)
        .fullScreenCover(item: $activeRoute) { route in
            editorCover(for: route)
        }
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private func editorCover(for route: EditorRoute) -> some View {
        let stack = NavigationStack {
            EditorView(store: store, onClose: { activeRoute = nil })
        }

        switch route {
        case .existing(let id):
            stack.navigationTransition(.zoom(sourceID: id, in: heroNamespace))
        case .post(let postID):
            stack.navigationTransition(.zoom(sourceID: postID, in: heroNamespace))
        case .newPhoto:
            stack
        }
    }
    #endif
}

#Preview {
    ContentView()
}

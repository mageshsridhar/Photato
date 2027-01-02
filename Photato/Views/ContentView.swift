import PhotatoCore
import SwiftUI

enum EditorRoute: Hashable {
    case existing(UUID)
    case post(UUID)
    case newPhoto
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
                    .navigationDestination(item: $activeRoute) { route in
                        editorDestination(for: route)
                    }
                }
            }

            Tab("Insights", systemImage: "chart.bar", value: .insights) {
                NavigationStack {
                    InsightsView(store: store)
                }
            }
        }
    }

    @ViewBuilder
    private func editorDestination(for route: EditorRoute) -> some View {
        #if os(iOS)
        Group {
            switch route {
            case .existing(let id):
                EditorView(store: store)
                    .navigationTransition(.zoom(sourceID: id, in: heroNamespace))
            case .post(let postID):
                EditorView(store: store)
                    .navigationTransition(.zoom(sourceID: postID, in: heroNamespace))
            case .newPhoto:
                EditorView(store: store)
            }
        }
        .toolbar(.hidden, for: .tabBar)
        #else
        EditorView(store: store)
        #endif
    }
}

#Preview {
    ContentView()
}

import PhotatoCore
import SwiftUI

struct ContentView: View {
    @State private var store = PhotatoStore()
    @State private var isShowingEditor = false

    var body: some View {
        NavigationStack {
            GalleryView(
                store: store,
                onOpenNewPhoto: { data in
                    isShowingEditor = true
                    Task { await store.importPhoto(data: data) }
                },
                onOpenNewPhotoURL: { url in
                    isShowingEditor = true
                    Task { await store.importPhoto(from: url) }
                },
                onOpenSample: { sample in
                    isShowingEditor = true
                    Task { await store.loadSample(sample) }
                },
                onSelectItem: { item in
                    isShowingEditor = true
                    Task { await store.openSavedItem(item) }
                }
            )
            .navigationDestination(isPresented: $isShowingEditor) {
                EditorView(store: store)
            }
        }
    }
}

#Preview {
    ContentView()
}

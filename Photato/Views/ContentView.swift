import SwiftUI

struct ContentView: View {
    @State private var store = PhotatoStore()
    @State private var isShowingGallery = false

    var body: some View {
        NavigationStack {
            EditorView(store: store) {
                isShowingGallery = true
            }
            .navigationDestination(isPresented: $isShowingGallery) {
                GalleryView(
                    store: store,
                    onSelectItem: { item in
                        isShowingGallery = false
                        Task { await store.openSavedItem(item) }
                    },
                    onDismiss: {
                        isShowingGallery = false
                    }
                )
            }
        }
    }
}

#Preview {
    ContentView()
}

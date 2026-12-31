import SwiftUI

struct ContentView: View {
    @State private var store = PhotatoStore()
    @State private var isShowingGallery = false

    var body: some View {
        NavigationStack {
            EditorView(store: store) {
                isShowingGallery = true
            }
            .sheet(isPresented: $isShowingGallery) {
                NavigationStack {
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
                #if os(macOS)
                .frame(minWidth: 620, minHeight: 540)
                #endif
            }
        }
    }
}

#Preview {
    ContentView()
}

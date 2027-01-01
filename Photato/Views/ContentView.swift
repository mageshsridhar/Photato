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
                    ContentUnavailableView(
                        "Gallery",
                        systemImage: "square.grid.2x2",
                        description: Text("\(store.items.count) saved photo(s). Full Gallery & IG 3:4 Grid coming in PR 7.")
                    )
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isShowingGallery = false }
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    ContentView()
}

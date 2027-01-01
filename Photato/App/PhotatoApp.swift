import SwiftUI

@main
struct PhotatoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        #if os(macOS)
        .defaultSize(width: 940, height: 800)
        #endif
    }
}

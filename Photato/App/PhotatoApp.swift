import SwiftUI

@main
struct PhotatoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        #if os(macOS)
        .defaultSize(width: 760, height: 820)
        #endif
    }
}

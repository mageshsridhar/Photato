import SwiftUI

@main
struct PhotatoApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                #if os(macOS)
                .frame(minWidth: 760, minHeight: 620)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 960, height: 800)
        .windowResizability(.contentMinSize)
        #endif
    }
}

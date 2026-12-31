import PhotatoCore
import SwiftUI

struct ContentView: View {
    private let spec = ExportSpec.instagramPortrait

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "photo.artframe")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text("Photato")
                    .font(.title2.weight(.semibold))

                Text("3:4 · \(spec.pixelWidth) × \(spec.pixelHeight)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
        }
    }
}

#Preview {
    ContentView()
}

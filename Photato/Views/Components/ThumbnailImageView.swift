import CoreGraphics
import Foundation
import PhotatoCore
import SwiftUI

nonisolated private enum ThumbnailLoader {
    @concurrent
    static func load(url: URL) async -> CGImage? {
        ImageLoader.loadOrientedCGImage(from: url, maxPixelSize: 640)
    }
}

/// On-demand async thumbnail loader with a clean 3:4 skeleton placeholder for lazy gallery scrolling.
struct ThumbnailImageView: View {
    let url: URL
    let cacheKey: String

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.quaternary)

            if let image {
                Image(decorative: image, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
        .task(id: cacheKey) {
            image = await ThumbnailLoader.load(url: url)
        }
    }
}

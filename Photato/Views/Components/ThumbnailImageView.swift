import CoreGraphics
import Foundation
import PhotatoCore
import SwiftUI

nonisolated private final class CachedCGImageBox: NSObject, Sendable {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
}

nonisolated private final class CachedAuraBox: NSObject, Sendable {
    let aura: PhotoAuraPalette
    init(_ aura: PhotoAuraPalette) { self.aura = aura }
}

/// Thread-safe in-memory cache for gallery thumbnails and their extracted ambient auras.
/// Avoids duplicate disk reads and JPEG decodes during grid animations, scrolling, and filmstrip display.
nonisolated final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let imageCache: NSCache<NSString, CachedCGImageBox> = {
        let cache = NSCache<NSString, CachedCGImageBox>()
        cache.countLimit = 140
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private let auraCache: NSCache<NSString, CachedAuraBox> = {
        let cache = NSCache<NSString, CachedAuraBox>()
        cache.countLimit = 140
        return cache
    }()

    func image(forKey key: String) -> CGImage? {
        imageCache.object(forKey: key as NSString)?.image
    }

    func aura(forKey key: String) -> PhotoAuraPalette? {
        auraCache.object(forKey: key as NSString)?.aura
    }

    func store(image: CGImage, aura: PhotoAuraPalette, forKey key: String) {
        let cost = image.bytesPerRow * image.height
        imageCache.setObject(CachedCGImageBox(image), forKey: key as NSString, cost: cost)
        auraCache.setObject(CachedAuraBox(aura), forKey: key as NSString)
    }

    func store(thumbnailData: Data, forKey key: String) {
        guard let image = ImageLoader.loadOrientedCGImage(from: thumbnailData, maxPixelSize: 640) else {
            return
        }
        let aura = PhotoAuraPalette.extract(from: image)
        store(image: image, aura: aura, forKey: key)
    }

    @concurrent
    static func load(url: URL, cacheKey: String) async -> (image: CGImage?, aura: PhotoAuraPalette?) {
        let cache = ThumbnailCache.shared
        if let cachedImage = cache.image(forKey: cacheKey),
           let cachedAura = cache.aura(forKey: cacheKey) {
            return (cachedImage, cachedAura)
        }
        guard let data = try? GalleryStore.coordinatedReadData(at: url),
              let decoded = ImageLoader.loadOrientedCGImage(from: data, maxPixelSize: 640) else {
            return (nil, nil)
        }
        let aura = PhotoAuraPalette.extract(from: decoded)
        cache.store(image: decoded, aura: aura, forKey: cacheKey)
        return (decoded, aura)
    }
}

/// On-demand async thumbnail loader backed by `ThumbnailCache` so already-seen prints render on frame 0.
struct ThumbnailImageView: View {
    let url: URL
    let cacheKey: String

    @State private var image: CGImage?

    init(url: URL, cacheKey: String) {
        self.url = url
        self.cacheKey = cacheKey
        _image = State(initialValue: ThumbnailCache.shared.image(forKey: cacheKey))
    }

    var body: some View {
        let displayImage = image ?? ThumbnailCache.shared.image(forKey: cacheKey)

        ZStack {
            Rectangle()
                .fill(.quaternary)

            if let displayImage {
                Image(decorative: displayImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
            }
        }
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
        .task(id: cacheKey) {
            if let cached = ThumbnailCache.shared.image(forKey: cacheKey) {
                if image !== cached {
                    image = cached
                }
                return
            }
            let loaded = await ThumbnailCache.load(url: url, cacheKey: cacheKey)
            if let loadedImage = loaded.image {
                image = loadedImage
            }
        }
    }
}

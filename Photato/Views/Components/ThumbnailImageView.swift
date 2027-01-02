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
/// Shows a clean loading indicator while decoding or waiting for an iCloud Drive thumbnail download, with automatic retry.
struct ThumbnailImageView: View {
    let url: URL
    let cacheKey: String
    let showsSpinner: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: CGImage?
    @State private var isLoading: Bool
    @State private var didExhaustRetries = false

    init(url: URL, cacheKey: String, showsSpinner: Bool = true) {
        self.url = url
        self.cacheKey = cacheKey
        self.showsSpinner = showsSpinner
        let cached = ThumbnailCache.shared.image(forKey: cacheKey)
        _image = State(initialValue: cached)
        _isLoading = State(initialValue: cached == nil)
    }

    var body: some View {
        let displayImage = image ?? ThumbnailCache.shared.image(forKey: cacheKey)

        ZStack {
            placeholderSurface

            if let displayImage {
                Image(decorative: displayImage, scale: 1.0)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else if showsSpinner {
                if didExhaustRetries && !isLoading {
                    Image(systemName: "photo")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(Color(white: 0.55))
                        .accessibilityHidden(true)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color(white: 0.42))
                        .accessibilityLabel("Loading photo")
                }
            }
        }
        .animation(
            reduceMotion ? .none : .easeOut(duration: 0.2),
            value: displayImage != nil
        )
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .clipped()
        .task(id: cacheKey) {
            if let cached = ThumbnailCache.shared.image(forKey: cacheKey) {
                if image !== cached {
                    image = cached
                }
                isLoading = false
                didExhaustRetries = false
                return
            }

            isLoading = true
            didExhaustRetries = false

            // Retry with gentle backoff so evicted iCloud Drive thumbnails or freshly written files load automatically
            let retryDelaysMs: [UInt64] = [0, 350, 750, 1_400, 2_200, 3_000]
            for delayMs in retryDelaysMs {
                if delayMs > 0 {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                }
                guard !Task.isCancelled else { return }

                let loaded = await ThumbnailCache.load(url: url, cacheKey: cacheKey)
                guard !Task.isCancelled else { return }
                if let loadedImage = loaded.image {
                    image = loadedImage
                    isLoading = false
                    didExhaustRetries = false
                    return
                }
            }

            isLoading = false
            didExhaustRetries = true
        }
    }

    /// Mimics the white-matted 3:4 print geometry so loading tiles never flash as blank flat white boxes.
    private var placeholderSurface: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.88) : Color(white: 0.92))
                .padding(.top, 7)
                .padding(.horizontal, 7)

            HStack {
                Capsule().fill(Color(white: 0.82)).frame(width: 34, height: 3.5)
                Spacer()
                Capsule().fill(Color(white: 0.86)).frame(width: 40, height: 3.5)
            }
            .padding(.horizontal, 7)
            .frame(height: 20)
        }
        .background(Color.white)
    }
}

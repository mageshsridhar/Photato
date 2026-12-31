import CoreGraphics
import Foundation
import ImageIO

/// Orientation-aware image loader backed by ImageIO (applies EXIF orientation 1–8 automatically).
public enum ImageLoader {
    /// Loads a right-side-up `CGImage` from encoded image data (HEIC, JPEG, PNG, DNG/RAW).
    /// Pass `maxPixelSize` to downsample large camera originals for fast interactive preview.
    public static func loadOrientedCGImage(from data: Data, maxPixelSize: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return decodeOriented(from: source, maxPixelSize: maxPixelSize)
    }

    public static func loadOrientedCGImage(from url: URL, maxPixelSize: Int? = nil) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }
        return decodeOriented(from: source, maxPixelSize: maxPixelSize)
    }

    private static func decodeOriented(from source: CGImageSource, maxPixelSize: Int?) -> CGImage? {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawW = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let rawH = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let maxDim = max(rawW, rawH)
        let targetMax = maxPixelSize ?? (maxDim > 0 ? maxDim : 4096)

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMax
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

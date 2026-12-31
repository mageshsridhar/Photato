import CoreGraphics
import Foundation

/// Normalized, resolution-independent crop state (works identically on live UI and 1080×1440 export).
public struct CropState: Codable, Equatable, Hashable, Sendable {
    public static let minZoom: Double = 1.0
    public static let maxZoom: Double = 3.0
    public static let identity = CropState()

    public var zoom: Double
    /// Normalized horizontal offset in `-1...1` across available overflow.
    public var panX: Double
    /// Normalized vertical offset in `-1...1` across available overflow.
    public var panY: Double

    public init(zoom: Double = 1.0, panX: Double = 0.0, panY: Double = 0.0) {
        self.zoom = zoom
        self.panX = panX
        self.panY = panY
    }

    public func clamped() -> CropState {
        CropState(
            zoom: min(max(zoom, Self.minZoom), Self.maxZoom),
            panX: min(max(panX, -1.0), 1.0),
            panY: min(max(panY, -1.0), 1.0)
        )
    }

    /// Computes the aspect-fill draw rectangle for `imageSize` inside `viewport`, shifted by normalized pan.
    public func imageDrawRect(imageSize: CGSize, in viewport: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, viewport.width > 0, viewport.height > 0 else {
            return viewport
        }
        let safe = clamped()
        let (dispWidth, dispHeight, maxPanX, maxPanY) = displayMetrics(imageSize: imageSize, viewportSize: viewport.size, zoom: safe.zoom)

        let centerX = viewport.midX + safe.panX * maxPanX
        let centerY = viewport.midY + safe.panY * maxPanY

        return CGRect(
            x: centerX - dispWidth / 2,
            y: centerY - dispHeight / 2,
            width: dispWidth,
            height: dispHeight
        )
    }

    /// Applies a 1:1 point/pixel drag delta in `viewportSize` coordinates and clamps to image bounds.
    public func applyingPanDelta(
        dx: Double,
        dy: Double,
        imageSize: CGSize,
        viewportSize: CGSize
    ) -> CropState {
        let safe = clamped()
        let (_, _, maxPanX, maxPanY) = displayMetrics(imageSize: imageSize, viewportSize: viewportSize, zoom: safe.zoom)

        let nextPanX = maxPanX > 0 ? safe.panX + (dx / maxPanX) : 0
        let nextPanY = maxPanY > 0 ? safe.panY + (dy / maxPanY) : 0
        return CropState(zoom: safe.zoom, panX: nextPanX, panY: nextPanY).clamped()
    }

    private func displayMetrics(
        imageSize: CGSize,
        viewportSize: CGSize,
        zoom: Double
    ) -> (width: Double, height: Double, maxPanX: Double, maxPanY: Double) {
        let imageAspect = imageSize.width / imageSize.height
        let viewAspect = viewportSize.width / viewportSize.height

        let baseWidth: Double
        let baseHeight: Double
        if imageAspect > viewAspect {
            baseHeight = viewportSize.height
            baseWidth = baseHeight * imageAspect
        } else {
            baseWidth = viewportSize.width
            baseHeight = baseWidth / imageAspect
        }

        let dispWidth = baseWidth * zoom
        let dispHeight = baseHeight * zoom
        let maxPanX = max(0, (dispWidth - viewportSize.width) / 2)
        let maxPanY = max(0, (dispHeight - viewportSize.height) / 2)
        return (dispWidth, dispHeight, maxPanX, maxPanY)
    }
}

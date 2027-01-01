import CoreGraphics
import Testing
@testable import PhotatoCore

@Suite("Crop Math & Locked 3:4 Mat Layout")
struct CropAndLayoutTests {
    @Test func `clamps zoom and normalized pan within valid bounds`() {
        let clamped = CropState(zoom: 0.4, panX: 2.5, panY: -4.0).clamped()
        #expect(clamped.zoom == 1.0)
        #expect(clamped.panX == 1.0)
        #expect(clamped.panY == -1.0)

        let overZoom = CropState(zoom: 9.0, panX: 0.25, panY: -0.5).clamped()
        #expect(overZoom.zoom == CropState.maxZoom)
        #expect(overZoom.panX == 0.25)
        #expect(overZoom.panY == -0.5)
    }

    @Test func `3:4 mat layout keeps top, left, and right padding identical and aligns Ribbon to photo edges`() {
        let layout = FrameLayout.make(canvasSize: CGSize(width: 1080, height: 1440))

        #expect(layout.photoRect.minX == layout.outerInset)
        #expect(layout.photoRect.minY == layout.outerInset)
        #expect(abs((1080 - layout.photoRect.maxX) - layout.outerInset) < 0.001)
        #expect(layout.ribbonRect.minX == layout.photoRect.minX)
        #expect(layout.ribbonRect.width == layout.photoRect.width)
        #expect(abs(layout.ribbonRect.maxY - 1440) < 0.001)
    }

    @Test func `aspect-fill image rect always covers entire photo viewport across extreme pans`() {
        let viewport = CGRect(x: 38, y: 38, width: 1004, height: 1300)
        let portrait2by3 = CGSize(width: 4000, height: 6000)
        let landscape3by2 = CGSize(width: 6000, height: 4000)

        for imageSize in [portrait2by3, landscape3by2] {
            for zoom in [1.0, 1.5, 2.5] {
                for panX in [-1.0, 0.0, 1.0] {
                    for panY in [-1.0, 0.0, 1.0] {
                        let crop = CropState(zoom: zoom, panX: panX, panY: panY)
                        let rect = crop.imageDrawRect(imageSize: imageSize, in: viewport)
                        #expect(rect.minX <= viewport.minX + 0.01)
                        #expect(rect.minY <= viewport.minY + 0.01)
                        #expect(rect.maxX >= viewport.maxX - 0.01)
                        #expect(rect.maxY >= viewport.maxY - 0.01)
                    }
                }
            }
        }
    }

    @Test func `panning by pixel delta moves proportionally and clamps cleanly at edge`() {
        let viewport = CGSize(width: 340, height: 440)
        let landscape = CGSize(width: 6000, height: 4000)
        let start = CropState(zoom: 1.0, panX: 0, panY: 0)

        let panned = start.applyingPanDelta(dx: 50, dy: 0, imageSize: landscape, viewportSize: viewport)
        #expect(panned.panX > 0)
        #expect(panned.panX <= 1.0)
        #expect(panned.panY == 0)

        let extreme = start.applyingPanDelta(dx: 50_000, dy: -50_000, imageSize: landscape, viewportSize: viewport)
        #expect(extreme.panX == 1.0)
        #expect(extreme.panY == 0.0) // landscape at 1.0x has zero vertical overflow
    }

    @Test func `two-group Ribbon layout pins left group to minX, right group to maxX, and preserves equal inner gaps`() {
        let resolved = RibbonLayout.resolve(
            availableWidth: 1004,
            leftItemWidths: [190, 95],
            rightItemWidths: [95, 130, 125],
            baseGroupGap: 28,
            minCenterGap: 24
        )

        #expect(resolved.scale == 1.0)
        #expect(resolved.leftPositions.first == 0)
        #expect(abs((resolved.leftPositions[1] - (resolved.leftPositions[0] + 190)) - 28) < 0.001)

        let rightEnd = resolved.rightPositions[2] + 125
        #expect(abs(rightEnd - 1004) < 0.001)
        let rGap1 = resolved.rightPositions[1] - (resolved.rightPositions[0] + 95)
        let rGap2 = resolved.rightPositions[2] - (resolved.rightPositions[1] + 130)
        #expect(abs(rGap1 - rGap2) < 0.001)
        #expect(resolved.rightPositions[0] - (resolved.leftPositions[1] + 95) >= 24)
    }

    @Test func `two-group Ribbon layout scales down gracefully when very long camera names would collide`() {
        let resolved = RibbonLayout.resolve(
            availableWidth: 1004,
            leftItemWidths: [420, 260],
            rightItemWidths: [140, 170, 160],
            baseGroupGap: 28,
            minCenterGap: 24
        )

        #expect(resolved.scale < 1.0)
        #expect(resolved.scale > 0.5)
        let leftEnd = resolved.leftPositions[1] + 260 * resolved.scale
        let centerGap = resolved.rightPositions[0] - leftEnd
        #expect(centerGap >= 24 * resolved.scale - 0.1)
    }
}

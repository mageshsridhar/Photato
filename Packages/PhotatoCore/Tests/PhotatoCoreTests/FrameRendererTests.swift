import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotatoCore

@Suite("1080×1440 sRGB Frame Renderer")
struct FrameRendererTests {
    @Test func `loads bundled Geist fonts for Ribbon typography`() {
        let medium = RibbonFont.ctFont(size: 25.5, semibold: false)
        let semibold = RibbonFont.ctFont(size: 25.5, semibold: true)

        #expect((CTFontCopyPostScriptName(medium) as String) == "Geist-Medium")
        #expect((CTFontCopyPostScriptName(semibold) as String) == "Geist-SemiBold")
    }

    @Test func `uses square exposure-box geometry for ISO icon`() {
        let vb = RibbonIcon.iso.viewBox
        #expect(vb.width == vb.height)
        let path = RibbonIcon.iso.path(in: CGRect(x: 0, y: 0, width: 24, height: 24))
        #expect(!path.isEmpty)
    }

    @Test func `exports exact 1080x1440 sRGB JPEG for Instagram`() throws {
        let source = try makeSolidCGImage(width: 800, height: 1200, red: 0.15, green: 0.35, blue: 0.55)
        let meta = PhotoMetadata(
            device: "iPhone 16 Pro",
            lens: "24mm",
            aperture: "ƒ/1.8",
            shutterSpeed: "1/2400s",
            iso: "ISO 64"
        )

        let jpegData = try FrameRenderer.exportJPEG(
            image: source,
            metadata: meta,
            crop: .identity,
            mat: .white,
            spec: .instagramPortrait
        )

        let imgSource = try #require(CGImageSourceCreateWithData(jpegData as CFData, nil))
        let uti = try #require(CGImageSourceGetType(imgSource)) as String
        #expect(uti == UTType.jpeg.identifier)

        let decoded = try #require(CGImageSourceCreateImageAtIndex(imgSource, 0, nil))
        #expect(decoded.width == 1080)
        #expect(decoded.height == 1440)
        #expect(decoded.colorSpace?.name == CGColorSpace.sRGB)
    }

    @Test(arguments: [
        (MatStyle.white, UInt8(255), UInt8(255), UInt8(255)),
        (MatStyle.paper, UInt8(246), UInt8(244), UInt8(239)),
        (MatStyle.dark,  UInt8(17),  UInt8(17),  UInt8(19))
    ])
    func `renders accurate mat background color and draws Ribbon ink`(
        mat: MatStyle,
        expectedR: UInt8,
        expectedG: UInt8,
        expectedB: UInt8
    ) throws {
        let source = try makeSolidCGImage(width: 600, height: 900, red: 0.8, green: 0.3, blue: 0.2)
        let meta = PhotoMetadata(
            device: "Sony A7 IV",
            lens: "35mm",
            aperture: "ƒ/2.0",
            shutterSpeed: "1/1250s",
            iso: "ISO 100"
        )

        let rendered = try FrameRenderer.renderCGImage(
            image: source,
            metadata: meta,
            crop: .identity,
            mat: mat,
            canvasSize: CGSize(width: 540, height: 720)
        )

        #expect(rendered.width == 540)
        #expect(rendered.height == 720)

        let corner = try samplePixel(rendered, x: 4, y: 4)
        #expect(abs(Int(corner.r) - Int(expectedR)) <= 2)
        #expect(abs(Int(corner.g) - Int(expectedG)) <= 2)
        #expect(abs(Int(corner.b) - Int(expectedB)) <= 2)

        // Center of photo must reflect source image color (reddish)
        let center = try samplePixel(rendered, x: 270, y: 320)
        #expect(center.r > 180 && center.g < 100 && center.b < 80)

        // Bottom Ribbon band must contain non-mat ink pixels (icons + typography)
        let hasInk = try regionContainsNonBackground(
            rendered,
            rect: CGRect(x: 18, y: 675, width: 504, height: 40),
            bg: (expectedR, expectedG, expectedB)
        )
        #expect(hasInk)
    }

    @Test func `loads EXIF-rotated JPEG right-side-up via ImageLoader`() throws {
        // Create 40x20 landscape raw pixels tagged with Orientation 6 (90° CW => 20x40 portrait)
        let raw = try makeSolidCGImage(width: 40, height: 20, red: 0.2, green: 0.7, blue: 0.3)
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let props: [CFString: Any] = [kCGImagePropertyOrientation: 6]
        CGImageDestinationAddImage(dest, raw, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))

        let oriented = try #require(ImageLoader.loadOrientedCGImage(from: data as Data, maxPixelSize: nil))
        #expect(oriented.width == 20)
        #expect(oriented.height == 40)
    }

    // MARK: - Helpers

    private func makeSolidCGImage(width: Int, height: Int, red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    private func samplePixel(_ image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        var pixel = [UInt8](repeating: 0, count: 4)
        let ctx = try #require(CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return (pixel[0], pixel[1], pixel[2])
    }

    private func regionContainsNonBackground(
        _ image: CGImage,
        rect: CGRect,
        bg: (UInt8, UInt8, UInt8)
    ) throws -> Bool {
        let w = Int(rect.width)
        let h = Int(rect.height)
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let drawY = -(image.height - Int(rect.maxY))
        ctx.draw(image, in: CGRect(x: -Int(rect.minX), y: drawY, width: image.width, height: image.height))

        for i in stride(from: 0, to: buf.count, by: 4) {
            let dr = abs(Int(buf[i]) - Int(bg.0))
            let dg = abs(Int(buf[i + 1]) - Int(bg.1))
            let db = abs(Int(buf[i + 2]) - Int(bg.2))
            if dr + dg + db > 60 { return true }
        }
        return false
    }
}

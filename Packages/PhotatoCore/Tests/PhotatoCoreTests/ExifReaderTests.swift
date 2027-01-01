import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import PhotatoCore

@Suite("EXIF Reader & Device Classifier")
struct ExifReaderTests {
    @Test(arguments: [
        "iPhone 16 Pro",
        "iPhone 15 Pro Max",
        "Google Pixel 9 Pro",
        "Pixel 8",
        "Samsung Galaxy S24 Ultra",
        "SM-S928U",
        "OnePlus 13",
        "Xiaomi 14 Ultra",
        "Nothing Phone (2)",
        "Vivo X100 Pro"
    ])
    func `classifies smartphone models as phone`(device: String) {
        #expect(DeviceClassifier.classify(device) == .phone)
    }

    @Test(arguments: [
        "Sony A7 IV",
        "ILCE-7M4",
        "Fujifilm X100VI",
        "Leica Q3",
        "Canon EOS R5",
        "Nikon Zf",
        "Ricoh GR IIIx",
        "Hasselblad X2D 100C"
    ])
    func `classifies dedicated cameras as camera`(device: String) {
        #expect(DeviceClassifier.classify(device) == .camera)
    }

    @Test func `formats fractional and whole-second shutter speeds`() {
        #expect(ExifFormatter.shutterSpeed(1.0 / 1250.0) == "1/1250s")
        #expect(ExifFormatter.shutterSpeed(1.0 / 60.0) == "1/60s")
        #expect(ExifFormatter.shutterSpeed(0.5) == "1/2s")
        #expect(ExifFormatter.shutterSpeed(1.0) == "1s")
        #expect(ExifFormatter.shutterSpeed(2.5) == "2.5s")
        #expect(ExifFormatter.shutterSpeed(30.0) == "30s")
        #expect(ExifFormatter.shutterSpeed(0) == nil)
    }

    @Test func `formats apertures with optical f-stop symbol`() {
        #expect(ExifFormatter.aperture(1.78) == "ƒ/1.8")
        #expect(ExifFormatter.aperture(2.0) == "ƒ/2.0")
        #expect(ExifFormatter.aperture(5.6) == "ƒ/5.6")
        #expect(ExifFormatter.aperture(11.0) == "ƒ/11")
        #expect(ExifFormatter.aperture(0) == nil)
    }

    @Test func `formats ISO values`() {
        #expect(ExifFormatter.iso(64) == "ISO 64")
        #expect(ExifFormatter.iso(1600) == "ISO 1600")
        #expect(ExifFormatter.iso(0) == nil)
    }

    @Test func `normalizes camera make and model without duplication`() {
        #expect(ExifFormatter.deviceName(make: "Apple", model: "iPhone 16 Pro") == "iPhone 16 Pro")
        #expect(ExifFormatter.deviceName(make: "FUJIFILM", model: "X100VI") == "Fujifilm X100VI")
        #expect(ExifFormatter.deviceName(make: "SONY", model: "ILCE-7M4") == "Sony A7 IV")
        #expect(ExifFormatter.deviceName(make: "LEICA CAMERA AG", model: "LEICA Q3") == "Leica Q3")
        #expect(ExifFormatter.deviceName(make: "Canon", model: "Canon EOS R5") == "Canon EOS R5")
    }

    @Test func `formats compact focal length for single-line Ribbon`() {
        #expect(ExifFormatter.lensLabel(focalLength35mm: 24, focalLength: 6.765, lensModel: "iPhone 16 Pro back triple camera 6.765mm f/1.78") == "24mm")
        #expect(ExifFormatter.lensLabel(focalLength35mm: nil, focalLength: 35.0, lensModel: "FE 35mm F1.4 GM") == "35mm")
        #expect(ExifFormatter.lensLabel(focalLength35mm: nil, focalLength: nil, lensModel: "Summilux 28mm") == "Summilux 28mm")
    }

    @Test func `reads embedded EXIF metadata from real JPEG bytes for iPhone photo`() throws {
        let jpegData = try makeTestJPEG(
            tiff: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone 16 Pro"
            ],
            exif: [
                kCGImagePropertyExifFNumber as String: 1.78,
                kCGImagePropertyExifExposureTime as String: 1.0 / 2400.0,
                kCGImagePropertyExifISOSpeedRatings as String: [64],
                kCGImagePropertyExifFocalLenIn35mmFilm as String: 24,
                kCGImagePropertyExifFocalLength as String: 6.765,
                kCGImagePropertyExifLensModel as String: "iPhone 16 Pro back triple camera 6.765mm f/1.78"
            ]
        )

        let meta = ExifReader.read(from: jpegData)
        #expect(meta.device == "iPhone 16 Pro")
        #expect(meta.resolvedDeviceKind == .phone)
        #expect(meta.lens == "24mm")
        #expect(meta.aperture == "ƒ/1.8")
        #expect(meta.shutterSpeed == "1/2400s")
        #expect(meta.iso == "ISO 64")
    }

    @Test func `reads embedded EXIF metadata from real JPEG bytes for dedicated camera`() throws {
        let jpegData = try makeTestJPEG(
            tiff: [
                kCGImagePropertyTIFFMake as String: "SONY",
                kCGImagePropertyTIFFModel as String: "ILCE-7M4"
            ],
            exif: [
                kCGImagePropertyExifFNumber as String: 2.0,
                kCGImagePropertyExifExposureTime as String: 1.0 / 1250.0,
                kCGImagePropertyExifISOSpeedRatings as String: [100],
                kCGImagePropertyExifFocalLength as String: 35.0,
                kCGImagePropertyExifLensModel as String: "FE 35mm F1.4 GM"
            ]
        )

        let meta = ExifReader.read(from: jpegData)
        #expect(meta.device == "Sony A7 IV")
        #expect(meta.resolvedDeviceKind == .camera)
        #expect(meta.lens == "35mm")
        #expect(meta.aperture == "ƒ/2.0")
        #expect(meta.shutterSpeed == "1/1250s")
        #expect(meta.iso == "ISO 100")
    }

    @Test func `returns empty safe fallback when image has no EXIF`() throws {
        let jpegData = try makeTestJPEG(tiff: [:], exif: [:])
        let meta = ExifReader.read(from: jpegData)
        #expect(meta.device == "")
        #expect(meta.lens == "")
        #expect(meta.aperture == "")
        #expect(meta.shutterSpeed == "")
        #expect(meta.iso == "")
        #expect(meta.resolvedDeviceKind == .camera)
    }

    @Test func `respects explicit device kind override`() {
        var meta = PhotoMetadata(device: "Custom Rig", lens: "50mm", aperture: "ƒ/1.4", shutterSpeed: "1/500s", iso: "ISO 200")
        #expect(meta.resolvedDeviceKind == .camera)
        meta.deviceKindOverride = .phone
        #expect(meta.resolvedDeviceKind == .phone)
    }

    // MARK: - Helper

    private func makeTestJPEG(tiff: [String: Any], exif: [String: Any]) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(
            data: nil,
            width: 16,
            height: 24,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 24))
        let cgImage = try #require(context.makeImage())

        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        var props: [String: Any] = [:]
        if !tiff.isEmpty { props[kCGImagePropertyTIFFDictionary as String] = tiff }
        if !exif.isEmpty { props[kCGImagePropertyExifDictionary as String] = exif }
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return data as Data
    }
}

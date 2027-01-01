import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generates realistic portrait 2:3 sample JPEGs with embedded EXIF for quick first-run testing.
enum SamplePhotoGenerator {
    enum Sample: String, CaseIterable {
        case coastalDusk
        case concreteLight
    }

    static func makeJPEG(sample: Sample) -> Data? {
        let width = 1200
        let height = 1800
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let size = CGSize(width: width, height: height)
        switch sample {
        case .coastalDusk:
            drawCoastalDusk(in: ctx, size: size)
        case .concreteLight:
            drawConcreteLight(in: ctx, size: size)
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }

        let props: [CFString: Any]
        switch sample {
        case .coastalDusk:
            props = [
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFMake: "SONY",
                    kCGImagePropertyTIFFModel: "ILCE-7M4"
                ],
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifFNumber: 2.0,
                    kCGImagePropertyExifExposureTime: 1.0 / 1250.0,
                    kCGImagePropertyExifISOSpeedRatings: [100],
                    kCGImagePropertyExifFocalLength: 35.0,
                    kCGImagePropertyExifLensModel: "FE 35mm F1.4 GM"
                ]
            ]
        case .concreteLight:
            props = [
                kCGImagePropertyTIFFDictionary: [
                    kCGImagePropertyTIFFMake: "Apple",
                    kCGImagePropertyTIFFModel: "iPhone 16 Pro"
                ],
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifFNumber: 1.78,
                    kCGImagePropertyExifExposureTime: 1.0 / 2400.0,
                    kCGImagePropertyExifISOSpeedRatings: [64],
                    kCGImagePropertyExifFocalLenIn35mmFilm: 24,
                    kCGImagePropertyExifFocalLength: 6.765
                ]
            ]
        }

        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    private static func drawCoastalDusk(in ctx: CGContext, size: CGSize) {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let w = size.width
        let h = size.height

        // Sky (CG bottom-up: top is h, horizon is 0.38*h)
        let skyColors = [
            CGColor(colorSpace: sRGB, components: [0.95, 0.82, 0.65, 1])!,
            CGColor(colorSpace: sRGB, components: [0.78, 0.54, 0.39, 1])!,
            CGColor(colorSpace: sRGB, components: [0.28, 0.37, 0.45, 1])!,
            CGColor(colorSpace: sRGB, components: [0.09, 0.14, 0.20, 1])!
        ] as CFArray
        if let grad = CGGradient(colorsSpace: sRGB, colors: skyColors, locations: [0, 0.22, 0.60, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h * 0.38), end: CGPoint(x: 0, y: h), options: [])
        }

        // Sun glow
        let sunColors = [
            CGColor(colorSpace: sRGB, components: [1.0, 0.96, 0.86, 0.95])!,
            CGColor(colorSpace: sRGB, components: [0.96, 0.74, 0.52, 0.45])!,
            CGColor(colorSpace: sRGB, components: [0.96, 0.74, 0.52, 0.0])!
        ] as CFArray
        if let sunGrad = CGGradient(colorsSpace: sRGB, colors: sunColors, locations: [0, 0.3, 1.0]) {
            let sunCenter = CGPoint(x: w * 0.64, y: h * 0.49)
            ctx.drawRadialGradient(sunGrad, startCenter: sunCenter, startRadius: 12, endCenter: sunCenter, endRadius: w * 0.38, options: [])
        }

        // Distant headland
        ctx.setFillColor(red: 0.19, green: 0.24, blue: 0.29, alpha: 1)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: h * 0.42))
        ctx.addQuadCurve(to: CGPoint(x: w * 0.44, y: h * 0.44), control: CGPoint(x: w * 0.22, y: h * 0.50))
        ctx.addQuadCurve(to: CGPoint(x: w * 0.78, y: h * 0.40), control: CGPoint(x: w * 0.60, y: h * 0.41))
        ctx.addLine(to: CGPoint(x: 0, y: h * 0.38))
        ctx.closePath()
        ctx.fillPath()

        // Sea
        let seaColors = [
            CGColor(colorSpace: sRGB, components: [0.06, 0.09, 0.12, 1])!,
            CGColor(colorSpace: sRGB, components: [0.11, 0.16, 0.21, 1])!,
            CGColor(colorSpace: sRGB, components: [0.24, 0.32, 0.39, 1])!,
            CGColor(colorSpace: sRGB, components: [0.61, 0.49, 0.44, 1])!
        ] as CFArray
        if let seaGrad = CGGradient(colorsSpace: sRGB, colors: seaColors, locations: [0, 0.28, 0.70, 1.0]) {
            ctx.drawLinearGradient(seaGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: h * 0.40), options: [])
        }

        // Sun shimmer lines on water
        for i in 0..<46 {
            let t = CGFloat(i) / 46.0
            let y = h * 0.39 - t * h * 0.36
            let span = (26 + CGFloat(i) * 4.2)
            let alpha = max(0.05, 0.36 - t * 0.30)
            ctx.setFillColor(red: 1.0, green: 0.88, blue: 0.72, alpha: alpha)
            let x = w * 0.64 - span / 2 + sin(CGFloat(i) * 1.7) * 16
            ctx.fill(CGRect(x: x, y: y, width: span * 0.7, height: 3.2))
        }

        // Foreground cliff
        ctx.setFillColor(red: 0.05, green: 0.07, blue: 0.09, alpha: 1)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: h * 0.26))
        ctx.addLine(to: CGPoint(x: w * 0.32, y: h * 0.19))
        ctx.addLine(to: CGPoint(x: w * 0.52, y: h * 0.07))
        ctx.addLine(to: CGPoint(x: w * 0.66, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.fillPath()
    }

    private static func drawConcreteLight(in ctx: CGContext, size: CGSize) {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let w = size.width
        let h = size.height

        let bgColors = [
            CGColor(colorSpace: sRGB, components: [0.38, 0.41, 0.45, 1])!,
            CGColor(colorSpace: sRGB, components: [0.62, 0.65, 0.68, 1])!,
            CGColor(colorSpace: sRGB, components: [0.81, 0.83, 0.85, 1])!
        ] as CFArray
        if let grad = CGGradient(colorsSpace: sRGB, colors: bgColors, locations: [0, 0.45, 1.0]) {
            ctx.drawLinearGradient(grad, start: CGPoint(x: w, y: 0), end: CGPoint(x: 0, y: h), options: [])
        }

        // Deep blue sky corner
        ctx.setFillColor(red: 0.22, green: 0.37, blue: 0.58, alpha: 1)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: w * 0.53, y: h))
        ctx.addLine(to: CGPoint(x: w, y: h))
        ctx.addLine(to: CGPoint(x: w, y: h * 0.53))
        ctx.closePath()
        ctx.fillPath()

        // Sunlit facade
        ctx.setFillColor(red: 0.90, green: 0.89, blue: 0.86, alpha: 1)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: h * 0.88))
        ctx.addLine(to: CGPoint(x: w * 0.78, y: h * 0.65))
        ctx.addLine(to: CGPoint(x: w * 0.78, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.fillPath()

        // Diagonal architectural shadow
        ctx.setFillColor(red: 0.09, green: 0.11, blue: 0.14, alpha: 0.56)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: h * 0.52))
        ctx.addLine(to: CGPoint(x: w * 0.78, y: h * 0.28))
        ctx.addLine(to: CGPoint(x: w * 0.78, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.fillPath()

        // Window slits
        for row in 0..<4 {
            let y = h * 0.72 - CGFloat(row) * h * 0.12
            ctx.setFillColor(red: 0.12, green: 0.14, blue: 0.18, alpha: 1)
            ctx.fill(CGRect(x: w * 0.15, y: y, width: w * 0.24, height: h * 0.038))
        }
    }
}

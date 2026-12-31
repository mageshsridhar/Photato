import Foundation
import ImageIO

/// Pure formatters for raw EXIF numeric and string tags into crisp Ribbon strings.
public enum ExifFormatter {
    private static let sonyAliases: [String: String] = [
        "ILCE-7M4": "Sony A7 IV",
        "ILCE-7M3": "Sony A7 III",
        "ILCE-7RM5": "Sony A7R V",
        "ILCE-7RM4": "Sony A7R IV",
        "ILCE-7SM3": "Sony A7S III",
        "ILCE-7CM2": "Sony A7C II",
        "ILCE-7CR": "Sony A7CR",
        "ILCE-7C": "Sony A7C",
        "ILCE-1": "Sony A1",
        "ILCE-9M3": "Sony A9 III",
        "ILCE-6700": "Sony A6700",
        "ZV-E1": "Sony ZV-E1",
        "ZV-E10": "Sony ZV-E10"
    ]

    public static func shutterSpeed(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        if seconds < 1.0 {
            let denominator = Int((1.0 / seconds).rounded())
            guard denominator > 0 else { return nil }
            return "1/\(denominator)s"
        }
        let rounded = (seconds * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return "\(Int(rounded))s"
        }
        return String(format: "%.1fs", rounded)
    }

    public static func aperture(_ fNumber: Double?) -> String? {
        guard let fNumber, fNumber > 0 else { return nil }
        let rounded = (fNumber * 10).rounded() / 10
        if rounded >= 10 && rounded == rounded.rounded() {
            return "ƒ/\(Int(rounded))"
        }
        return String(format: "ƒ/%.1f", rounded)
    }

    public static func iso(_ value: Int?) -> String? {
        guard let value, value > 0 else { return nil }
        return "ISO \(value)"
    }

    public static func deviceName(make rawMake: String?, model rawModel: String?) -> String {
        let make = rawMake?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let model = rawModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !model.isEmpty else { return cleanBrand(make) }

        let upperModel = model.uppercased()
        if let sonyFriendly = sonyAliases[upperModel] {
            return sonyFriendly
        }

        // Apple devices already carry their clean marketing name in Model ("iPhone 16 Pro").
        if make.caseInsensitiveCompare("Apple") == .orderedSame {
            return model
        }

        // Leica models often repeat "LEICA" in both Make ("LEICA CAMERA AG") and Model ("LEICA Q3").
        if upperModel.hasPrefix("LEICA ") {
            let rest = model.dropFirst(6).trimmingCharacters(in: .whitespaces)
            return "Leica \(rest)"
        }

        let cleanedMake = cleanBrand(make)
        guard !cleanedMake.isEmpty else { return model }
        if model.lowercased().hasPrefix(cleanedMake.lowercased()) {
            return model
        }
        return "\(cleanedMake) \(model)"
    }

    public static func lensLabel(
        focalLength35mm: Double?,
        focalLength: Double?,
        lensModel rawLensModel: String?
    ) -> String {
        if let f35 = focalLength35mm, f35 > 0 {
            return "\(Int(f35.rounded()))mm"
        }
        if let fl = focalLength, fl > 0 {
            return "\(Int(fl.rounded()))mm"
        }
        return rawLensModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func cleanBrand(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        switch raw.uppercased() {
        case "FUJIFILM": return "Fujifilm"
        case "SONY", "SONY CORPORATION": return "Sony"
        case "NIKON", "NIKON CORPORATION": return "Nikon"
        case "CANON", "CANON INC.": return "Canon"
        case "LEICA CAMERA AG", "LEICA": return "Leica"
        case "RICOH IMAGING COMPANY, LTD.", "RICOH": return "Ricoh"
        case "HASSELBLAD": return "Hasselblad"
        case "PANASONIC": return "Panasonic"
        case "OM DIGITAL SOLUTIONS": return "OM System"
        default: return raw
        }
    }
}

/// Native ImageIO EXIF reader supporting HEIC, RAW/DNG, JPEG, TIFF, and PNG on iOS, iPadOS, and macOS.
public enum ExifReader {
    public static func read(from data: Data) -> PhotoMetadata {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return .empty
        }
        return parse(properties: props)
    }

    public static func read(from url: URL) -> PhotoMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else {
            return .empty
        }
        return parse(properties: props)
    }

    private static func parse(properties: [CFString: Any]) -> PhotoMetadata {
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]

        let make = tiff[kCGImagePropertyTIFFMake] as? String
        let model = tiff[kCGImagePropertyTIFFModel] as? String
        let device = ExifFormatter.deviceName(make: make, model: model)

        let f35 = (exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? NSNumber)?.doubleValue
        let focal = (exif[kCGImagePropertyExifFocalLength] as? NSNumber)?.doubleValue
        let lensModel = exif[kCGImagePropertyExifLensModel] as? String
        let lens = ExifFormatter.lensLabel(focalLength35mm: f35, focalLength: focal, lensModel: lensModel)

        let fNumber = (exif[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue
        let aperture = ExifFormatter.aperture(fNumber) ?? ""

        let exposure = (exif[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue
        let shutter = ExifFormatter.shutterSpeed(exposure) ?? ""

        let isoRatings = exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber]
        let iso = ExifFormatter.iso(isoRatings?.first?.intValue) ?? ""

        return PhotoMetadata(
            device: device,
            lens: lens,
            aperture: aperture,
            shutterSpeed: shutter,
            iso: iso
        )
    }
}

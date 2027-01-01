import CoreGraphics
import CoreText
import Foundation

/// Bundled Geist typography for the Photato mat Ribbon, shared identically between SwiftUI preview and CoreText export.
public enum RibbonFont {
    private static let fontFileNames = ["Geist-Medium", "Geist-SemiBold"]

    private static let isRegistered: Bool = {
        var loadedAny = false
        for name in fontFileNames {
            let url = Bundle.module.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
                ?? Bundle.module.url(forResource: name, withExtension: "ttf")
            guard let url else { continue }
            var error: Unmanaged<CFError>?
            let ok = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
            if ok {
                loadedAny = true
            } else {
                // Already registered in process also counts as available
                loadedAny = true
            }
        }
        return loadedAny
    }()

    /// Registers the bundled Geist font files for the current process (idempotent, thread-safe).
    @discardableResult
    public static func registerIfNeeded() -> Bool {
        isRegistered
    }

    public static func postScriptName(semibold: Bool) -> String {
        _ = isRegistered
        return semibold ? "Geist-SemiBold" : "Geist-Medium"
    }

    public static func ctFont(size: CGFloat, semibold: Bool) -> CTFont {
        _ = isRegistered
        let psName = postScriptName(semibold: semibold)

        let featureSettings: [[CFString: Any]] = [[
            kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
            kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector
        ]]

        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontNameAttribute: psName,
            kCTFontFeatureSettingsAttribute: featureSettings
        ] as CFDictionary)

        let candidate = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        let resolvedName = CTFontCopyPostScriptName(candidate) as String
        if resolvedName == psName {
            return candidate
        }

        // Graceful fallback to system sans-serif if font registration ever fails
        let uiType: CTFontUIFontType = semibold ? .emphasizedSystem : .system
        let fallback = CTFontCreateUIFontForLanguage(uiType, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue" as CFString, size, nil)
        let fallbackDesc = CTFontDescriptorCreateWithAttributes([
            kCTFontFeatureSettingsAttribute: featureSettings
        ] as CFDictionary)
        return CTFontCreateCopyWithAttributes(fallback, size, nil, fallbackDesc)
    }
}

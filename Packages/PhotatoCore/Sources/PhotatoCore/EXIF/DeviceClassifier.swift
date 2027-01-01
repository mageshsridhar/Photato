import Foundation

/// Infers whether a device name corresponds to a smartphone or a dedicated camera.
public enum DeviceClassifier {
    public static func classify(_ deviceName: String) -> DeviceKind {
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .camera }
        let phonePattern = /\b(iphone|pixel|galaxy|samsung|oneplus|xiaomi|redmi|poco|nothing\s*phone|oppo|vivo|huawei|xperia|motorola|moto\s|honor|realme|zenfone|rog\s*phone|sm-[a-z0-9]+)\b/.ignoresCase()
        return trimmed.contains(phonePattern) ? .phone : .camera
    }
}

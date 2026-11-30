import AppKit
import STalkCore

/// Colours in `.stui`: `#RRGGBB`, `#RRGGBBAA`, or the name of a semantic NSColor (`labelColor`, `systemBlueColor`, …).
public enum STUIColor {
    /// Semantic colour names offered by the inspector (any `NSColor` class property ending in `Color` is accepted).
    public static let semanticNames = [
        "labelColor", "secondaryLabelColor", "tertiaryLabelColor", "linkColor", "controlAccentColor", "controlColor",
        "controlBackgroundColor", "textColor", "textBackgroundColor", "windowBackgroundColor", "underPageBackgroundColor",
        "separatorColor", "selectedContentBackgroundColor", "systemRedColor", "systemOrangeColor", "systemYellowColor",
        "systemGreenColor", "systemMintColor", "systemTealColor", "systemCyanColor", "systemBlueColor", "systemIndigoColor",
        "systemPurpleColor", "systemPinkColor", "systemBrownColor", "systemGrayColor", "clearColor", "blackColor", "whiteColor",
    ]

    public static func parse(_ s: String) -> NSColor? {
        if s.hasPrefix("#") {
            let hex = s.dropFirst()
            guard hex.count == 6 || hex.count == 8, let v = UInt64(hex, radix: 16) else { return nil }
            let n = hex.count == 6 ? (v << 8) | 0xFF : v
            func c(_ shift: UInt64) -> CGFloat { CGFloat((n >> shift) & 0xFF) / 255 }
            return NSColor(srgbRed: c(24), green: c(16), blue: c(8), alpha: c(0))
        }
        guard s.hasSuffix("Color"), s.allSatisfy({ $0.isLetter }) else { return nil }
        let sel = NSSelectorFromString(s)
        let cls: AnyObject = NSColor.self
        guard cls.responds(to: sel), let c = cls.perform(sel)?.takeUnretainedValue() as? NSColor else { return nil }
        return c
    }

    /// `#RRGGBB` (or `#RRGGBBAA` when not opaque) in sRGB.
    public static func hex(_ color: NSColor) -> String {
        guard let c = color.usingColorSpace(.sRGB) else { return "#000000" }
        func b(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        let rgb = String(format: "#%02X%02X%02X", b(c.redComponent), b(c.greenComponent), b(c.blueComponent))
        return c.alphaComponent < 1 ? rgb + String(format: "%02X", b(c.alphaComponent)) : rgb
    }
}

/// Fonts in `.stui`: `{ "size": 13, "weight": "regular|medium|semibold|bold", "monospaced": false }` (all optional).
public enum STUIFont {
    public static let weights = ["regular", "medium", "semibold", "bold"]
    public static let defaultValue: JSONValue = .object(["size": .number(13), "weight": .string("regular")])

    public static func isValid(_ v: JSONValue) -> Bool {
        guard let o = v.object else { return false }
        for (k, x) in o {
            switch k {
            case "size": guard let n = x.number, n >= 1, n <= 512 else { return false }
            case "weight": guard let w = x.string, weights.contains(w) else { return false }
            case "monospaced": guard x.bool != nil else { return false }
            default: return false
            }
        }
        return true
    }

    public static func font(_ v: JSONValue) -> NSFont {
        let size = CGFloat(v["size"]?.number ?? 13)
        let weight: NSFont.Weight
        switch v["weight"]?.string ?? "regular" {
        case "medium": weight = .medium
        case "semibold": weight = .semibold
        case "bold": weight = .bold
        default: weight = .regular
        }
        return v["monospaced"]?.bool == true ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
    }

    /// Canonical form (so that `{"size": 13}` and the default compare equal).
    public static func normalized(_ v: JSONValue) -> JSONValue {
        var o: [String: JSONValue] = ["size": .number(v["size"]?.number ?? 13), "weight": .string(v["weight"]?.string ?? "regular")]
        if v["monospaced"]?.bool == true { o["monospaced"] = .bool(true) }
        return .object(o)
    }
}

import AppKit

/// Shorthands for declaring component properties. The setter closures get the live view (already cast).
@MainActor
public enum P {
    /// Wraps a typed setter: the property is ignored on views of another class (e.g. a CustomView placeholder).
    public static func on<T, X>(_ f: @escaping (T, X) -> Void) -> (NSView, X) -> Void {
        { v, x in if let t = v as? T { f(t, x) } }
    }

    public static func string(_ name: String, _ label: String, _ def: String, _ set: @escaping (NSView, String) -> Void) -> STUIProperty {
        STUIProperty(name, label, .string, .string(def), apply: { v, x, _ in if let s = x.string { set(v, s) } })
    }
    public static func text(_ name: String, _ label: String, _ def: String, _ set: @escaping (NSView, String) -> Void) -> STUIProperty {
        STUIProperty(name, label, .text, .string(def), apply: { v, x, _ in if let s = x.string { set(v, s) } })
    }
    public static func symbol(_ name: String, _ label: String, _ def: String, _ set: @escaping (NSView, String) -> Void) -> STUIProperty {
        STUIProperty(name, label, .symbol, .string(def), apply: { v, x, _ in if let s = x.string { set(v, s) } })
    }
    public static func number(_ name: String, _ label: String, _ def: Double, min: Double = -1_000_000, max: Double = 1_000_000,
                              step: Double = 1, integer: Bool = false, _ set: @escaping (NSView, Double) -> Void) -> STUIProperty {
        STUIProperty(name, label, .number(min: min, max: max, step: step, integer: integer), .number(def),
                     apply: { v, x, _ in if let n = x.number { set(v, n) } })
    }
    public static func bool(_ name: String, _ label: String, _ def: Bool, _ set: @escaping (NSView, Bool) -> Void) -> STUIProperty {
        STUIProperty(name, label, .bool, .bool(def), apply: { v, x, _ in if let b = x.bool { set(v, b) } })
    }
    public static func choice(_ name: String, _ label: String, _ options: [String], _ def: String, _ set: @escaping (NSView, String) -> Void) -> STUIProperty {
        STUIProperty(name, label, .choice(options), .string(def), apply: { v, x, _ in if let s = x.string { set(v, s) } })
    }
    /// A colour; the default (null) passes nil so the control uses its own default colour.
    public static func color(_ name: String, _ label: String, default def: String? = nil, _ set: @escaping (NSView, NSColor?) -> Void) -> STUIProperty {
        STUIProperty(name, label, .color, def.map { .string($0) } ?? .null,
                     apply: { v, x, _ in set(v, x.string.flatMap { STUIColor.parse($0) }) })
    }
    public static func font(name: String = "font", label: String = "Font", _ set: @escaping (NSView, NSFont) -> Void) -> STUIProperty {
        STUIProperty(name, label, .font, STUIFont.defaultValue, apply: { v, x, _ in set(v, STUIFont.font(x)) })
    }
    public static func list(_ name: String, _ label: String, _ def: [String], _ set: @escaping (NSView, [String]) -> Void) -> STUIProperty {
        STUIProperty(name, label, .stringList, .strings(def), apply: { v, x, _ in if let s = x.strings { set(v, s) } })
    }
    public static func size(_ name: String, _ label: String, _ def: CGSize, _ set: @escaping (NSView, CGSize) -> Void) -> STUIProperty {
        STUIProperty(name, label, .size, .numbers([def.width, def.height]),
                     apply: { v, x, _ in if let n = x.numbers, n.count == 2 { set(v, CGSize(width: n[0], height: n[1])) } })
    }
    public static func insets(_ name: String, _ label: String, _ set: @escaping (NSView, NSEdgeInsets) -> Void) -> STUIProperty {
        STUIProperty(name, label, .insets, .numbers([0, 0, 0, 0]),
                     apply: { v, x, _ in if let n = x.numbers, n.count == 4 { set(v, NSEdgeInsets(top: n[0], left: n[1], bottom: n[2], right: n[3])) } })
    }

    // MARK: common properties

    public static var enabled: STUIProperty { bool("enabled", "Enabled", true, on { (c: NSControl, b: Bool) in c.isEnabled = b }) }
    public static var controlFont: STUIProperty { font(on { (c: NSControl, f: NSFont) in c.font = f }) }
    public static var alignment: STUIProperty {
        choice("alignment", "Alignment", ["left", "center", "right"], "left", on { (c: NSControl, s: String) in
            c.alignment = s == "center" ? .center : s == "right" ? .right : .left
        })
    }
}

extension STUIProperty {
    /// Added to every component except Window and Tab.
    @MainActor public static let common: [STUIProperty] = [
        STUIProperty("hidden", "Hidden", .bool, .bool(false), apply: { v, x, ctx in
            guard let b = x.bool else { return }
            // In the builder hidden views stay visible (faded) so that they can be selected.
            if ctx.design { v.alphaValue = b ? 0.35 : 1 } else { v.isHidden = b }
        }),
        STUIProperty("toolTip", "Tool Tip", .string, .string(""), apply: { v, x, _ in
            if let s = x.string { v.toolTip = s.isEmpty ? nil : s }
        }),
    ]
}

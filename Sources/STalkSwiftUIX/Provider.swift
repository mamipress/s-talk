import AppKit
import STalkUI

/// Registers the SwiftUIX adapters with the component registry (`STalkSwiftUIX.register()` at launch).
public struct SwiftUIXProvider: STUIProvider {
    public static let providerName = "SwiftUIX"
    public var name: String { SwiftUIXProvider.providerName }
    public init() {}

    @MainActor public func components() -> [STUIComponent] {
        func make(_ kind: String, _ display: String, _ symbol: String, _ w: CGFloat, _ h: CGFloat, _ f: @escaping () -> NSView) -> STUIComponent {
            STUIComponent(kind: kind, displayName: display, category: "SwiftUIX", provider: name, symbol: symbol,
                          defaultSize: CGSize(width: w, height: h), make: { _, _ in f() })
        }
        let search = make("SearchBar", "Search Bar", "magnifyingglass.circle", 180, 24) { STUIXSearchBar(frame: NSRect(x: 0, y: 0, width: 180, height: 24)) }
        search.properties = [
            P.string("text", "Text", "", P.on { (v: STUIXSearchBar, s: String) in v.text = s }),
            P.string("placeholder", "Placeholder", "Search", P.on { (v: STUIXSearchBar, s: String) in v.placeholder = s }),
            P.bool("bezeled", "Bezeled", true, P.on { (v: STUIXSearchBar, b: Bool) in v.bezeled = b }),
        ]
        search.action = STUIXHostView.event("action", "Action (Return)")
        search.events = [STUIXHostView.event("changed", "Changed")]

        let text = make("PlaceholderTextView", "Text View with Placeholder", "text.bubble", 240, 100) {
            STUIXPlaceholderTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 100))
        }
        text.properties = [
            P.text("text", "Text", "", P.on { (v: STUIXPlaceholderTextView, s: String) in v.text = s }),
            P.string("placeholder", "Placeholder", "Type here…", P.on { (v: STUIXPlaceholderTextView, s: String) in v.placeholder = s }),
            P.number("fontSize", "Font Size", 13, min: 6, max: 96, integer: true, P.on { (v: STUIXPlaceholderTextView, n: Double) in v.fontSize = n }),
            P.bool("editable", "Editable", true, P.on { (v: STUIXPlaceholderTextView, b: Bool) in v.editable = b }),
        ]
        text.events = [STUIXHostView.event("changed", "Changed")]

        let activity = make("ActivityIndicator", "Activity Indicator", "circle.dotted", 32, 32) { STUIXActivityIndicator(frame: NSRect(x: 0, y: 0, width: 32, height: 32)) }
        activity.properties = [
            P.choice("style", "Style", ["mini", "small", "regular", "large"], "small", P.on { (v: STUIXActivityIndicator, s: String) in v.style = s }),
        ]

        let path = make("PathControl", "Path Control", "folder", 240, 24) { STUIXPathControl(frame: NSRect(x: 0, y: 0, width: 240, height: 24)) }
        path.properties = [
            P.string("path", "Path", "", P.on { (v: STUIXPathControl, s: String) in v.path = s }),
            P.string("placeholder", "Placeholder", "No path", P.on { (v: STUIXPathControl, s: String) in v.placeholder = s }),
            P.bool("popUp", "Pop-Up Style", false, P.on { (v: STUIXPathControl, b: Bool) in v.popUp = b }),
        ]
        path.action = STUIXHostView.event("action", "Path Clicked")
        return [search, text, activity, path]
    }
}

@MainActor
public enum STalkSwiftUIX {
    /// Adds the SwiftUIX components to the registry (palette group "SwiftUIX").
    public static func register() { STUIRegistry.shared.register(SwiftUIXProvider()) }
}

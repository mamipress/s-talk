import AppKit
import STalkCore

/// Editor type of a component property (the inspector builds its editor from it; the loader validates values with it).
public enum STUIPropertyType {
    case string
    case text                                   // multi-line string
    case number(min: Double, max: Double, step: Double, integer: Bool)
    case bool
    case choice([String])
    case color                                  // "#RRGGBB[AA]" or a semantic name; null = the control's default
    case font
    case stringList
    case symbol                                 // SF Symbol name
    case size                                   // [width, height]
    case insets                                 // [top, left, bottom, right]

    public func accepts(_ v: JSONValue) -> Bool {
        switch self {
        case .string, .text, .symbol: return v.string != nil
        case .number(let lo, let hi, _, _): guard let n = v.number else { return false }; return n >= lo && n <= hi
        case .bool: return v.bool != nil
        case .choice(let options): return v.string.map { options.contains($0) } ?? false
        case .color: return v.isNull || (v.string.flatMap { STUIColor.parse($0) } != nil)
        case .font: return STUIFont.isValid(v)
        case .stringList: return v.strings != nil
        case .size: return v.numbers.map { $0.count == 2 && $0.allSatisfy { $0 >= 0 } } ?? false
        case .insets: return v.numbers.map { $0.count == 4 } ?? false
        }
    }

    /// What `accepts` expects, for warnings.
    public var expectation: String {
        switch self {
        case .string, .text, .symbol: return "a string"
        case .number(let lo, let hi, _, _): return "a number from \(JSONWriter.number(lo)) to \(JSONWriter.number(hi))"
        case .bool: return "true or false"
        case .choice(let o): return "one of " + o.joined(separator: ", ")
        case .color: return "a color (#RRGGBB, #RRGGBBAA or a semantic name such as labelColor)"
        case .font: return "a font object {size, weight, monospaced}"
        case .stringList: return "an array of strings"
        case .size: return "[width, height]"
        case .insets: return "[top, left, bottom, right]"
        }
    }
}

/// Information available while a property is applied.
public struct STUIApplyContext {
    /// Directory of the `.stui` file (for image files), or the working directory.
    public var baseDirectory: String
    /// True in the builder (design mode): no animations, hidden views stay visible.
    public var design: Bool
    public init(baseDirectory: String, design: Bool) { self.baseDirectory = baseDirectory; self.design = design }
}

/// An editable property of a component. `apply` sets the value on the live view (values are validated first).
public struct STUIProperty {
    public let name: String
    public let label: String
    public let type: STUIPropertyType
    public let defaultValue: JSONValue
    /// Shown in the inspector's Identity section (e.g. the class of a CustomView).
    public var identity = false
    /// Applied when the view is created rather than afterwards (CustomView's className).
    public var atCreation = false
    public let apply: (NSView, JSONValue, STUIApplyContext) -> Void
    /// Reads the current value back from a live view (nil when the property is write-only).
    public var read: ((NSView) -> JSONValue)?

    public init(_ name: String, _ label: String, _ type: STUIPropertyType, _ defaultValue: JSONValue,
                apply: @escaping (NSView, JSONValue, STUIApplyContext) -> Void, read: ((NSView) -> JSONValue)? = nil) {
        self.name = name; self.label = label; self.type = type; self.defaultValue = defaultValue; self.apply = apply; self.read = read
    }

    /// True when a value equals the default (and need not be stored).
    public func isDefault(_ v: JSONValue) -> Bool {
        if case .font = type { return STUIFont.normalized(v) == STUIFont.normalized(defaultValue) }
        return v == defaultValue
    }
}

/// Calls a target selector on the owner when a component event happens. Retained by the loaded UI.
public final class STUIEventSink: NSObject {
    public let handler: (Any?) -> Void
    var tokens: [NSObjectProtocol] = []
    public init(_ handler: @escaping (Any?) -> Void) { self.handler = handler }
    @objc public func fire(_ sender: Any?) { handler(sender) }
    /// Fires on a notification posted by `object`.
    public func observe(_ name: Notification.Name, of object: AnyObject) {
        tokens.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] n in self?.fire(n.object) })
    }
    deinit { for t in tokens { NotificationCenter.default.removeObserver(t) } }
}

/// An event a component can send to the owner (the primary action or an extra event such as `changed`).
public struct STUIEvent {
    public let name: String
    public let label: String
    /// Connects the event of a live view to a sink (target/action, delegate or notification).
    public let connect: (NSView, STUIEventSink) -> Void
    public init(_ name: String, _ label: String, connect: @escaping (NSView, STUIEventSink) -> Void) {
        self.name = name; self.label = label; self.connect = connect
    }

    /// The target/action of an NSControl (or of the control returned by `control`).
    public static func controlAction(_ label: String = "Action", control: @escaping (NSView) -> NSControl? = { $0 as? NSControl }) -> STUIEvent {
        STUIEvent("action", label) { v, sink in
            guard let c = control(v) else { return }
            c.target = sink
            c.action = #selector(STUIEventSink.fire(_:))
        }
    }

    public static func notification(_ name: String, _ label: String, _ note: Notification.Name, object: @escaping (NSView) -> AnyObject? = { $0 }) -> STUIEvent {
        STUIEvent(name, label) { v, sink in if let o = object(v) { sink.observe(note, of: o) } }
    }
}

/// How a component holds children.
public enum STUIContainerKind {
    case none
    /// Children are subviews of `contentView(view)`, placed by their frames.
    case views
    /// Children are arranged subviews of an NSStackView (frames give only their sizes).
    case stack
    /// Children are `Tab` nodes (NSTabView items).
    case tabs
}

/// Description of a component kind: how to make it, what can be edited, what it sends.
public final class STUIComponent {
    public let kind: String
    public var displayName: String
    public var category: String
    public var provider: String
    public var symbol: String
    public var defaultSize: CGSize
    public var container: STUIContainerKind = .none
    /// Kinds allowed as children (nil: any component that is not a root or a Tab).
    public var childKinds: [String]?
    /// Not offered in the palette (Window, Tab).
    public var hiddenFromPalette = false
    public var properties: [STUIProperty] = []
    public var action: STUIEvent?
    public var events: [STUIEvent] = []
    public var canBeOutlet = true
    /// Makes the view; gets the node's stored props (for creation-time properties) and the apply context.
    public var make: ([String: JSONValue], STUIApplyContext) -> NSView
    /// Where children go (Box: its content view, ScrollView: its document view).
    public var contentView: (NSView) -> NSView = { $0 }
    /// The object an outlet, `ui at:` and the owner connection get (TableView: the table inside its scroll view).
    public var primaryObject: (NSView) -> AnyObject = { $0 }
    /// Connects the owner beyond actions and events (TableView: dataSource and delegate).
    public var connectOwner: ((NSView, AnyObject) -> Void)?
    /// Children created with a new instance in the builder (TabView: two tabs).
    public var initialChildren: () -> [STUINode] = { [] }

    public init(kind: String, displayName: String? = nil, category: String, provider: String, symbol: String,
                defaultSize: CGSize, make: @escaping ([String: JSONValue], STUIApplyContext) -> NSView) {
        self.kind = kind; self.displayName = displayName ?? kind; self.category = category; self.provider = provider
        self.symbol = symbol; self.defaultSize = defaultSize; self.make = make
    }

    public func property(_ name: String) -> STUIProperty? { properties.first { $0.name == name } }
    public var allEvents: [STUIEvent] { (action.map { [$0] } ?? []) + events }
    public var isContainer: Bool { if case .none = container { return false }; return true }

    public func accepts(child kind: String) -> Bool {
        guard isContainer else { return false }
        if let k = childKinds { return k.contains(kind) }
        return kind != "Window" && kind != "Tab"
    }
}

/// A set of components (the built-in AppKit components, the SwiftUIX adapters, …).
public protocol STUIProvider {
    var name: String { get }
    @MainActor func components() -> [STUIComponent]
}

/// Kind name → component. The AppKit provider is always registered; others are added by the host app.
@MainActor
public final class STUIRegistry {
    public static let shared = STUIRegistry()
    public private(set) var components: [String: STUIComponent] = [:]
    public private(set) var providerNames: [String] = []
    /// Posted when providers change (the builder's palette reloads).
    public static let didChange = Notification.Name("STUIRegistryDidChange")

    private init() { register(AppKitProvider()) }

    public func register(_ p: STUIProvider) {
        unregister(p.name)
        providerNames.append(p.name)
        for c in p.components() {
            if c.kind != "Window" && c.kind != "Tab" {
                for common in STUIProperty.common where c.property(common.name) == nil { c.properties.append(common) }
            }
            components[c.kind] = c
        }
        NotificationCenter.default.post(name: STUIRegistry.didChange, object: self)
    }

    /// Removes a provider's components (selftests: loading without the SwiftUIX provider).
    public func unregister(_ name: String) {
        providerNames.removeAll { $0 == name }
        components = components.filter { $0.value.provider != name }
        NotificationCenter.default.post(name: STUIRegistry.didChange, object: self)
    }

    public func component(_ kind: String) -> STUIComponent? { components[kind] }

    /// Palette order: providers in registration order, then category, then display name.
    public var paletteComponents: [STUIComponent] {
        components.values.filter { !$0.hiddenFromPalette }.sorted {
            let pa = providerNames.firstIndex(of: $0.provider) ?? 99, pb = providerNames.firstIndex(of: $1.provider) ?? 99
            if pa != pb { return pa < pb }
            let ca = AppKitProvider.categoryOrder.firstIndex(of: $0.category) ?? 99, cb = AppKitProvider.categoryOrder.firstIndex(of: $1.category) ?? 99
            if ca != cb { return ca < cb }
            if $0.category != $1.category { return $0.category < $1.category }
            return $0.displayName < $1.displayName
        }
    }
}

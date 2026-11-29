import AppKit
import SwiftUI
import STalkUI

/// Base of the SwiftUIX adapters: an ordinary NSView that hosts a SwiftUI view in an NSHostingView. Subclasses keep
/// their configuration in an ObservableObject model and expose it as `@objc dynamic` properties, so KVC, the
/// builder's inspector and Smalltalk (`(ui at: 'search') setText: 'x'`) all work on it like on any NSView.
@objc(STUIXHostView)
open class STUIXHostView: NSView {
    /// Event handlers set by the loader (event name → handler). Adapters call `fire(_:)`.
    public var handlers: [String: (Any?) -> Void] = [:]
    private(set) var hosting: NSView?

    public override init(frame: NSRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { fatalError("not used") }

    /// Installs the SwiftUI content, filling the view.
    public func host<V: View>(_ content: V) {
        hosting?.removeFromSuperview()
        let h = NSHostingView(rootView: content)
        h.frame = bounds
        h.autoresizingMask = [.width, .height]
        addSubview(h)
        hosting = h
    }

    public func fire(_ event: String) { handlers[event]?(self) }

    /// An STUIEvent connected through `handlers`.
    public static func event(_ name: String, _ label: String) -> STUIEvent {
        STUIEvent(name, label) { v, sink in (v as? STUIXHostView)?.handlers[name] = { [sink] s in sink.fire(s) } }
    }
}

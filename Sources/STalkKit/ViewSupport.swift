import AppKit

/// Opaque window background (semantic colour), so that content views render correctly in both
/// appearances and in cached snapshots.
final class WindowBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// Puts a text view into a scroll view with matching initial widths: a document view wider than its
/// clip view would keep that surplus through autoresizing and never wrap lines.
func embedInScrollView(_ tv: NSTextView) -> NSScrollView {
    let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
    sv.hasVerticalScroller = true
    sv.autohidesScrollers = true
    sv.borderType = .noBorder
    sv.drawsBackground = true
    tv.frame = NSRect(origin: .zero, size: sv.contentSize)
    tv.minSize = NSSize(width: 0, height: sv.contentSize.height)
    tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.autoresizingMask = [.width]
    tv.textContainer?.widthTracksTextView = true
    sv.documentView = tv
    return sv
}

/// Public class name for display: skips private cluster subclasses (__NSCFNumber -> NSNumber).
func displayClassName(_ cls: AnyClass) -> String {
    let real = NSStringFromClass(cls)
    var c: AnyClass? = cls
    while let k = c {
        let n = NSStringFromClass(k)
        if !(n.hasPrefix("_") || n.hasPrefix("NSTaggedPointer") || n.hasPrefix("NSCF")) {
            // Toll-free bridged CF classes (__NSCFString ...) sit under the mutable class whether or not
            // the instance is mutable; show the immutable name rather than claim mutability.
            if real.hasPrefix("__NSCF"), n.hasPrefix("NSMutable") { return "NS" + n.dropFirst(9) }
            return n
        }
        c = class_getSuperclass(k)
    }
    return real
}

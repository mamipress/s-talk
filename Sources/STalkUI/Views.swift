import AppKit

/// Content view of a loaded window (and of the builder's canvas): window background, Window properties.
public final class STUIRootView: NSView {
    public var title = "Window" { didSet { if window?.contentView === self { window?.title = title }; onChange?() } }
    public var resizable = true { didSet { if let w = window, w.contentView === self { applyStyle(w) }; onChange?() } }
    public var minContentSize = CGSize(width: 0, height: 0) { didSet { if window?.contentView === self { window?.contentMinSize = minContentSize } } }
    public var designSize = CGSize(width: 480, height: 320) {
        didSet {
            if let w = window, w.contentView === self { w.setContentSize(designSize) } else { setFrameSize(designSize) }
            onChange?()
        }
    }
    /// The builder redraws its window frame when the title or size changes.
    public var onChange: (() -> Void)?

    public override var isOpaque: Bool { true }
    public override func draw(_ dirtyRect: NSRect) {
        // Since macOS 14 views do not clip to their bounds by default: fill only our own area.
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    func applyStyle(_ w: NSWindow) {
        if resizable { w.styleMask.insert(.resizable) } else { w.styleMask.remove(.resizable) }
    }
}

/// Plain container (`View`), optionally with a background colour.
public final class STUIContainerView: NSView {
    public var backgroundColor: NSColor? { didSet { needsDisplay = true } }
    public override func draw(_ dirtyRect: NSRect) {
        guard let c = backgroundColor else { return }
        c.setFill()
        dirtyRect.intersection(bounds).fill()
    }
}

/// Document view of a `ScrollView` (flipped: content starts at the top).
public final class STUIScrollDocumentView: NSView {
    public override var isFlipped: Bool { true }
}

/// Content of one tab (`Tab` node) of a TabView.
public final class STUITabContentView: NSView {
    public weak var item: NSTabViewItem?
    public var title = "Tab" { didSet { item?.label = title } }
}

/// NSStackView that keeps the alignment name so that it can be re-mapped when the orientation changes.
public final class STUIStackView: NSStackView {
    public var alignmentName = "leading" { didSet { updateAlignment() } }
    /// The `.stui` distribution. `fillProportionally` is built by the loader from the children's frame sizes
    /// (AppKit's own version uses intrinsic sizes), so the stack itself is set to `.fill` for it.
    public var distributionName = "gravity" {
        didSet {
            let map: [String: NSStackView.Distribution] = ["fill": .fill, "fillEqually": .fillEqually, "fillProportionally": .fill,
                                                           "equalSpacing": .equalSpacing, "equalCentering": .equalCentering]
            distribution = map[distributionName] ?? .gravityAreas
        }
    }
    public override var orientation: NSUserInterfaceLayoutOrientation { didSet { updateAlignment() } }
    func updateAlignment() {
        switch (orientation, alignmentName) {
        case (.vertical, "center"): alignment = .centerX
        case (.vertical, "trailing"): alignment = .trailing
        case (.vertical, _): alignment = .leading
        case (_, "center"): alignment = .centerY
        case (_, "trailing"): alignment = .bottom
        default: alignment = .top
        }
    }
}

/// ImageView showing an SF Symbol or an image file (relative to the `.stui` file).
public final class STUIImageView: NSImageView {
    public var symbolName = "photo" { didSet { update() } }
    public var fileName = "" { didSet { update() } }
    public var baseDirectory = ""
    func update() {
        if !fileName.isEmpty {
            let path = fileName.hasPrefix("/") ? fileName : (baseDirectory as NSString).appendingPathComponent(fileName)
            if let img = NSImage(contentsOfFile: path) { image = img; return }
        }
        image = symbolName.isEmpty ? nil : NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
    }
}

/// Stands in for a component that cannot be made (unknown kind, missing custom class). Visible, never crashes;
/// the node keeps its JSON so that saving preserves it.
public final class STUIPlaceholderView: NSView {
    public let message: String
    public init(message: String, frame: NSRect = NSRect(x: 0, y: 0, width: 120, height: 40)) {
        self.message = message
        super.init(frame: frame)
        toolTip = message
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        NSColor.systemOrange.withAlphaComponent(0.12).setFill()
        let p = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
        p.fill()
        NSColor.systemOrange.setStroke()
        p.lineWidth = 1
        p.setLineDash([4, 3], count: 2, phase: 0)
        p.stroke()
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        let s = NSAttributedString(string: "⚠︎ " + message, attributes: attrs)
        let h = min(s.boundingRect(with: r.insetBy(dx: 4, dy: 0).size, options: [.usesLineFragmentOrigin]).height, r.height)
        s.draw(with: NSRect(x: r.minX + 4, y: r.midY - h / 2, width: r.width - 8, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

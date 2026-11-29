import AppKit
import STalkUI

/// Window chrome drawn around the designed content (title bar with the window's title).
final class DesignFrameView: NSView {
    static let titleHeight: CGFloat = 28
    var title = "" { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 12
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.set()
        let outline = NSBezierPath(roundedRect: b, xRadius: 10, yRadius: 10)
        NSColor.windowBackgroundColor.setFill()
        outline.fill()
        NSGraphicsContext.restoreGraphicsState()
        // Title bar.
        NSGraphicsContext.saveGraphicsState()
        outline.addClip()
        let bar = NSRect(x: 0, y: 0, width: b.width, height: DesignFrameView.titleHeight)
        NSColor.controlBackgroundColor.blended(withFraction: 0.04, of: .labelColor)?.setFill()
        bar.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: DesignFrameView.titleHeight - 1, width: b.width, height: 1).fill()
        NSGraphicsContext.restoreGraphicsState()
        for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            c.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: 12 + CGFloat(i) * 20, y: 8, width: 12, height: 12)).fill()
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        (title as NSString).draw(in: NSRect(x: 80, y: 6, width: max(0, b.width - 160), height: 18), withAttributes: attrs)
        NSColor.separatorColor.setStroke()
        outline.lineWidth = 1
        outline.stroke()
    }
}

/// The centre of the builder: the live views of the document inside a window frame, with the design overlay on top.
@MainActor
final class CanvasView: NSView {
    static let margin: CGFloat = 40
    let frameView = DesignFrameView()
    let overlay = OverlayView()
    private(set) var rootView: STUIRootView?
    private(set) var build: STUIBuild?
    /// Called when the magnification changed (keys, menu or pinch).
    var onZoom: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(frameView)
        overlay.canvas = self
        addSubview(overlay)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
    }

    /// Recreates all live views from the model; answers the build warnings.
    @discardableResult
    func rebuild(_ doc: STUIDocument, baseDirectory: String) -> [String] {
        rootView?.removeFromSuperview()
        let b = STUIBuild(context: STUIApplyContext(baseDirectory: baseDirectory, design: true))
        let root: STUIRootView
        do { root = try b.buildRoot(doc.root) } catch {
            root = STUIRootView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
            root.addSubview(STUIPlaceholderView(message: "\(error)", frame: NSRect(x: 20, y: 20, width: 440, height: 280)))
        }
        // Children keep their model frames while the window size is edited (the model is rebuilt afterwards).
        root.autoresizesSubviews = false
        build = b
        rootView = root
        frameView.addSubview(root)
        root.onChange = { [weak self] in self?.layoutDesign() }
        layoutDesign()
        // Pins and stacks are placed by Auto Layout: lay out now so that hit-testing sees the final frames.
        root.layoutSubtreeIfNeeded()
        return b.warnings
    }

    func layoutDesign() {
        guard let root = rootView else { return }
        let size = root.frame.size
        frameView.title = root.title
        frameView.frame = NSRect(x: CanvasView.margin, y: CanvasView.margin, width: size.width, height: size.height + DesignFrameView.titleHeight)
        root.setFrameOrigin(NSPoint(x: 0, y: DesignFrameView.titleHeight))
        // The visible area in canvas units (smaller than the scroll view when zoomed in).
        let visible = enclosingScrollView?.documentVisibleRect.size ?? .zero
        setFrameSize(NSSize(width: max(frameView.frame.maxX + CanvasView.margin, visible.width),
                            height: max(frameView.frame.maxY + CanvasView.margin, visible.height)))
        overlay.frame = bounds
        overlay.needsDisplay = true
        frameView.needsDisplay = true
    }

    /// Keeps the canvas at least as large as the visible area when the window or split view resizes.
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let clip = superview else { return }
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutDesign() }
        }
        guard let scroll = enclosingScrollView else { return }
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: scroll, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutDesign(); self?.onZoom?() }
        }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        overlay.frame = bounds
    }

    func view(for node: STUINode) -> NSView? { build?.view(for: node) }

    /// The node's view in overlay coordinates (nil when it is not on screen, e.g. in a hidden tab).
    func rect(of node: STUINode) -> NSRect? {
        guard let v = view(for: node), v.window != nil, v.isDescendant(of: frameView) else { return nil }
        return overlay.convert(v.bounds, from: v)
    }

    /// Where children of a container node go, in overlay coordinates (origin = top-left of the content).
    func contentRect(of node: STUINode) -> NSRect? {
        guard let v = view(for: node), v.window != nil, let comp = STUIRegistry.shared.component(node.kind) else { return nil }
        let content = comp.contentView(v)
        return overlay.convert(content.bounds, from: content)
    }

    /// The view children of a node are placed in (for frame conversions).
    func contentView(of node: STUINode) -> NSView? {
        guard let v = view(for: node), let comp = STUIRegistry.shared.component(node.kind) else { return nil }
        return comp.contentView(v)
    }
}

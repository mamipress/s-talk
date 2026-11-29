import AppKit

/// Canvas zoom: the magnification of the canvas's scroll view. Everything inside (live views and overlay) is
/// scaled together, so hit-testing, snapping and guides keep working in canvas points; the overlay only
/// divides its line widths and handle sizes by the zoom so that they keep their size on screen.
extension CanvasView {
    static let minZoom: CGFloat = 0.5
    static let maxZoom: CGFloat = 4
    static let zoomSteps: [CGFloat] = [0.5, 0.75, 1, 1.5, 2, 3, 4]

    var zoom: CGFloat { enclosingScrollView?.magnification ?? 1 }

    /// The next step above or below a zoom factor.
    static func step(from z: CGFloat, up: Bool) -> CGFloat {
        if up { return zoomSteps.first { $0 > z + 0.01 } ?? maxZoom }
        return zoomSteps.last { $0 < z - 0.01 } ?? minZoom
    }

    /// Zooms and brings `focus` (canvas coordinates) to the middle of the visible area. Without a focus: the
    /// designed window when it fits, else the middle of what is visible now.
    func setZoom(_ z: CGFloat, focus: NSPoint? = nil) {
        guard let scroll = enclosingScrollView else { return }
        let clamped = min(max(z, CanvasView.minZoom), CanvasView.maxZoom)
        let v = scroll.documentVisibleRect
        scroll.magnification = clamped
        layoutDesign()
        let now = scroll.documentVisibleRect.size
        let f = frameView.frame
        let target = focus ?? NSPoint(x: f.width <= now.width ? f.midX : v.midX, y: f.height <= now.height ? f.midY : v.midY)
        let x = min(max(target.x - now.width / 2, 0), max(bounds.width - now.width, 0))
        let y = min(max(target.y - now.height / 2, 0), max(bounds.height - now.height, 0))
        scroll.contentView.scroll(to: NSPoint(x: x, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        onZoom?()
    }
}

extension BuilderWindowController {
    /// Canvas zoom factor (1 = 100%).
    public var zoom: CGFloat { canvas.zoom }

    /// Zooms the canvas (0.5…4), keeping the selection in view.
    public func setZoom(_ z: CGFloat) {
        let rects = selection.filter { !$0.isRoot }.compactMap { canvas.rect(of: $0) }
        let box = rects.first.map { first in rects.dropFirst().reduce(first) { $0.union($1) } }
        canvas.setZoom(z, focus: box.map { NSPoint(x: $0.midX, y: $0.midY) })
    }

    func zoomChanged() {
        zoomButton.title = "\(Int((zoom * 100).rounded()))%"
        canvas.overlay.needsDisplay = true
    }

    /// − 100% + at the right end of the status line.
    func zoomControls() -> [NSView] {
        func small(_ symbol: String, _ action: Selector, _ tip: String) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: action)
            b.isBordered = false
            b.controlSize = .small
            b.toolTip = tip
            return b
        }
        zoomButton.target = self
        zoomButton.action = #selector(zoomActualSize(_:))
        zoomButton.isBordered = false
        zoomButton.controlSize = .small
        zoomButton.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        zoomButton.contentTintColor = .secondaryLabelColor
        zoomButton.toolTip = "Canvas zoom — click for 100% (⌘0)"
        zoomButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        return [small("minus.magnifyingglass", #selector(zoomOut(_:)), "Zoom out (⌘−)"), zoomButton,
                small("plus.magnifyingglass", #selector(zoomIn(_:)), "Zoom in (⌘+)")]
    }
}

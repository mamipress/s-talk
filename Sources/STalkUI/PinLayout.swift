import AppKit

extension STUIBuild {
    /// Distances from a view's frame edges to its alignment rectangle, in design terms (top = visual top).
    /// Auto Layout positions alignment rectangles; `.stui` frames and pins are about frames.
    struct Outsets { var left: CGFloat = 0, right: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0 }

    static func outsets(_ v: NSView) -> Outsets {
        let f = NSRect(x: 0, y: 0, width: 200, height: 100)
        let a = v.alignmentRect(forFrame: f)
        // A view's own alignment insets are in its superview's orientation: minY is the bottom unless that is flipped.
        let flipped = v.superview?.isFlipped ?? false
        return Outsets(left: a.minX - f.minX, right: f.maxX - a.maxX,
                       top: flipped ? a.minY - f.minY : f.maxY - a.maxY, bottom: flipped ? f.maxY - a.maxY : a.minY - f.minY)
    }

    /// Builds the NSLayoutConstraints of the children of a frame-placed container that have `pins`.
    /// Children without pins keep their frame and autoresizing mask.
    func applyPins(of node: STUINode, in content: NSView) {
        var siblings: [String: NSView] = [:]
        for c in node.children { if let v = view(for: c), v.superview === content { siblings[c.id] = v } }
        for c in node.children {
            guard let v = siblings[c.id], let pins = c.pins else { continue }
            let f = c.frame ?? CGRect(origin: CGPoint(x: 20, y: 20), size: v.frame.size)
            let o = STUIBuild.outsets(v)
            v.translatesAutoresizingMaskIntoConstraints = false
            var out: [NSLayoutConstraint] = []
            func add(_ c: NSLayoutConstraint, _ priority: Float) { c.priority = NSLayoutConstraint.Priority(priority); out.append(c) }
            func other(_ pin: STUIPin, _ edge: String) -> NSView? {
                guard let id = pin.to else { return nil }
                if let s = siblings[id], id != c.id { return s }
                warn("\(STUIBuild.describe(c)): pins.\(edge) refers to '\(id)', which is not a sibling (pinned to the parent instead)")
                return nil
            }
            // An edge that competes with a maximum size gives way to the window (see STAGE5-BUILDER-NOTES).
            let strong: Float = 998, weak = STUIBuild.yielding.rawValue

            // Horizontal.
            if let p = pins.left {
                if let s = other(p, "left") { add(v.leftAnchor.constraint(equalTo: s.rightAnchor, constant: p.value + o.left + STUIBuild.outsets(s).right), strong) }
                else { add(v.leftAnchor.constraint(equalTo: content.leftAnchor, constant: p.value + o.left), strong) }
            }
            if let p = pins.right {
                let pr = pins.left != nil && pins.maxWidth != nil ? weak : strong
                if let s = other(p, "right") { add(s.leftAnchor.constraint(equalTo: v.rightAnchor, constant: p.value + o.right + STUIBuild.outsets(s).left), pr) }
                else { add(content.rightAnchor.constraint(equalTo: v.rightAnchor, constant: p.value + o.right), pr) }
            }
            if pins.left == nil && pins.right == nil {
                if let cx = pins.centerX { add(v.centerXAnchor.constraint(equalTo: content.centerXAnchor, constant: cx + (o.left - o.right) / 2), strong) }
                else { add(v.leftAnchor.constraint(equalTo: content.leftAnchor, constant: f.minX + o.left), strong) }
            }
            let size = pins.clamped(f.size)
            let dw = o.left + o.right, dh = o.top + o.bottom
            if pins.left == nil || pins.right == nil { add(v.widthAnchor.constraint(equalToConstant: max(size.width - dw, 0)), strong) }
            if let m = pins.minWidth { add(v.widthAnchor.constraint(greaterThanOrEqualToConstant: max(m - dw, 0)), 999) }
            if let m = pins.maxWidth { add(v.widthAnchor.constraint(lessThanOrEqualToConstant: max(m - dw, 0)), 999) }

            // Vertical (layout anchors are visual: `top` is the top edge whether or not the parent is flipped).
            if let p = pins.top {
                if let s = other(p, "top") { add(v.topAnchor.constraint(equalTo: s.bottomAnchor, constant: p.value + o.top + STUIBuild.outsets(s).bottom), strong) }
                else { add(v.topAnchor.constraint(equalTo: content.topAnchor, constant: p.value + o.top), strong) }
            }
            if let p = pins.bottom {
                let pr = pins.top != nil && pins.maxHeight != nil ? weak : strong
                if let s = other(p, "bottom") { add(s.topAnchor.constraint(equalTo: v.bottomAnchor, constant: p.value + o.bottom + STUIBuild.outsets(s).top), pr) }
                else { add(content.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: p.value + o.bottom), pr) }
            }
            if pins.top == nil && pins.bottom == nil {
                if let cy = pins.centerY { add(v.centerYAnchor.constraint(equalTo: content.centerYAnchor, constant: cy + (o.top - o.bottom) / 2), strong) }
                else { add(v.topAnchor.constraint(equalTo: content.topAnchor, constant: f.minY + o.top), strong) }
            }
            if pins.top == nil || pins.bottom == nil { add(v.heightAnchor.constraint(equalToConstant: max(size.height - dh, 0)), strong) }
            if let m = pins.minHeight { add(v.heightAnchor.constraint(greaterThanOrEqualToConstant: max(m - dh, 0)), 999) }
            if let m = pins.maxHeight { add(v.heightAnchor.constraint(lessThanOrEqualToConstant: max(m - dh, 0)), 999) }
            NSLayoutConstraint.activate(out)
        }
    }
}

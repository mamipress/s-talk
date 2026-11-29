import AppKit

extension STUIBuild {
    /// Below the priority at which a window keeps its size (500): constraints this weak never resize the window.
    static let yielding = NSLayoutConstraint.Priority(480)

    /// After the children of a StackView are in place: with a fill distribution the children's sizes along the
    /// stack must give way (otherwise their sum fixes the stack's length, and with it the window's).
    /// - `fill`: the longest child (the last one of equals) takes up the difference; the others keep their size.
    /// - `fillEqually`: equal lengths.
    /// - `fillProportionally`: the lengths keep the ratio of the frame sizes.
    func finishStack(_ node: STUINode, _ view: NSView) {
        guard let stack = view as? STUIStackView, ["fill", "fillEqually", "fillProportionally"].contains(stack.distributionName) else { return }
        let horizontal = stack.orientation == .horizontal
        let kids: [(view: NSView, c: NSLayoutConstraint)] = stack.arrangedSubviews.compactMap { v in
            stackSizes[ObjectIdentifier(v)].map { (v, horizontal ? $0.width : $0.height) }
        }
        guard !kids.isEmpty else { return }
        func length(_ v: NSView) -> NSLayoutDimension { horizontal ? v.widthAnchor : v.heightAnchor }
        /// Ties the children's lengths together; their own lengths then only say what to prefer when nothing else does.
        func tie(_ ratio: (CGFloat) -> CGFloat) {
            for k in kids { k.c.priority = NSLayoutConstraint.Priority(50) }
            guard let first = kids.first else { return }
            for k in kids.dropFirst() {
                let c = length(k.view).constraint(equalTo: length(first.view), multiplier: ratio(k.c.constant))
                c.priority = NSLayoutConstraint.Priority(999)
                c.isActive = true
            }
        }
        switch stack.distributionName {
        case "fill":
            for k in kids { k.c.priority = STUIBuild.yielding }
            var longest = 0
            for (i, k) in kids.enumerated() where k.c.constant >= kids[longest].c.constant { longest = i }
            kids[longest].c.priority = NSLayoutConstraint.Priority(STUIBuild.yielding.rawValue - 10)
        case "fillEqually":
            tie { _ in 1 }
        default:
            let base = max(kids[0].c.constant, 1)
            tie { max($0, 1) / base }
        }
    }
}

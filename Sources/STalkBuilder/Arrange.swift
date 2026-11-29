import AppKit
import STalkUI

/// Alignment, distribution and same-size commands for a multiple selection.
public enum ArrangeCommand: String, CaseIterable {
    case alignLeft, alignHorizontalCenters, alignRight, alignTop, alignVerticalCenters, alignBottom
    case distributeHorizontally, distributeVertically, sameWidth, sameHeight

    public var title: String {
        switch self {
        case .alignLeft: return "Align Left Edges"
        case .alignHorizontalCenters: return "Align Horizontal Centers"
        case .alignRight: return "Align Right Edges"
        case .alignTop: return "Align Top Edges"
        case .alignVerticalCenters: return "Align Vertical Centers"
        case .alignBottom: return "Align Bottom Edges"
        case .distributeHorizontally: return "Distribute Horizontally"
        case .distributeVertically: return "Distribute Vertically"
        case .sameWidth: return "Make Same Width"
        case .sameHeight: return "Make Same Height"
        }
    }

    var symbol: String {
        switch self {
        case .alignLeft: return "align.horizontal.left"
        case .alignHorizontalCenters: return "align.horizontal.center"
        case .alignRight: return "align.horizontal.right"
        case .alignTop: return "align.vertical.top"
        case .alignVerticalCenters: return "align.vertical.center"
        case .alignBottom: return "align.vertical.bottom"
        case .distributeHorizontally: return "distribute.horizontal"
        case .distributeVertically: return "distribute.vertical"
        case .sameWidth: return "arrow.left.and.right"
        case .sameHeight: return "arrow.up.and.down"
        }
    }

    /// Items needed in the selection.
    var minimum: Int { self == .distributeHorizontally || self == .distributeVertically ? 3 : 2 }
    var changesSize: Bool { self == .sameWidth || self == .sameHeight }

    /// New rectangles for `rects` (any common coordinate space with y growing downwards).
    /// Edges align to the bounding box of all; centres to its centre; distribution keeps the outermost items and
    /// equalises the gaps; same size copies the first rectangle's width or height.
    public func apply(to rects: [CGRect]) -> [CGRect] {
        guard rects.count >= minimum, let first = rects.first else { return rects }
        let box = rects.dropFirst().reduce(first) { $0.union($1) }
        func spread(_ lo: KeyPath<CGRect, CGFloat>, _ size: KeyPath<CGRect, CGFloat>, _ set: (inout CGRect, CGFloat) -> Void) -> [CGRect] {
            let order = rects.indices.sorted { rects[$0][keyPath: lo] < rects[$1][keyPath: lo] }
            let total = rects.reduce(CGFloat(0)) { $0 + $1[keyPath: size] }
            let span = (box[keyPath: size] - total) / CGFloat(rects.count - 1)
            var out = rects
            var at = box[keyPath: lo]
            for i in order { set(&out[i], at); at += rects[i][keyPath: size] + span }
            return out
        }
        switch self {
        case .alignLeft: return rects.map { $0.offsetBy(dx: box.minX - $0.minX, dy: 0) }
        case .alignRight: return rects.map { $0.offsetBy(dx: box.maxX - $0.maxX, dy: 0) }
        case .alignHorizontalCenters: return rects.map { $0.offsetBy(dx: box.midX - $0.midX, dy: 0) }
        case .alignTop: return rects.map { $0.offsetBy(dx: 0, dy: box.minY - $0.minY) }
        case .alignBottom: return rects.map { $0.offsetBy(dx: 0, dy: box.maxY - $0.maxY) }
        case .alignVerticalCenters: return rects.map { $0.offsetBy(dx: 0, dy: box.midY - $0.midY) }
        case .distributeHorizontally: return spread(\.minX, \.width) { $0.origin.x = $1 }
        case .distributeVertically: return spread(\.minY, \.height) { $0.origin.y = $1 }
        case .sameWidth: return rects.map { CGRect(x: $0.minX, y: $0.minY, width: first.width, height: $0.height) }
        case .sameHeight: return rects.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: first.height) }
        }
    }
}

extension BuilderWindowController {
    /// Nodes of the selection a command can change: placed by frames (same-size also takes stack children).
    func arrangeable(_ cmd: ArrangeCommand) -> [STUINode] {
        selection.filter { n in !n.isRoot && n.kind != "Tab" && canvas.rect(of: n) != nil && (cmd.changesSize || !isInStack(n)) }
    }

    public func canArrange(_ cmd: ArrangeCommand) -> Bool { arrangeable(cmd).count >= cmd.minimum }

    /// Runs an arrange command on the selection as one undo step. The items may have different parents: the
    /// arithmetic is done in canvas coordinates. Answers false (with a message) when there are too few items.
    @discardableResult
    public func arrange(_ cmd: ArrangeCommand) -> Bool {
        let nodes = arrangeable(cmd)
        guard nodes.count >= cmd.minimum else {
            report("\(cmd.title): select at least \(cmd.minimum) components")
            NSSound.beep()
            return false
        }
        let rects = nodes.map { canvas.rect(of: $0) ?? .zero }
        let changes = zip(nodes, zip(rects, cmd.apply(to: rects))).map { n, r -> (STUINode, CGRect) in
            let f = canvas.overlay.modelFrame(n)
            return (n, CGRect(x: f.minX + r.1.minX - r.0.minX, y: f.minY + r.1.minY - r.0.minY, width: f.width + r.1.width - r.0.width,
                              height: f.height + r.1.height - r.0.height))
        }
        uiDocument.setFrames(changes, name: cmd.title)
        report("")
        return true
    }
}

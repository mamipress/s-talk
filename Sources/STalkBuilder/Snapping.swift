import AppKit
import STalkUI

/// Snapping of moved/resized frames (in the parent's top-left coordinates) to sibling edges and to an 8-point grid.
struct Snapper {
    static let grid: CGFloat = 8
    static let threshold: CGFloat = 5

    /// A guide line in parent coordinates: vertical (x) or horizontal (y).
    enum Guide: Equatable { case x(CGFloat), y(CGFloat) }

    /// Candidate edges: siblings that are not moving, and the parent's edges.
    let xs: [CGFloat]
    let ys: [CGFloat]
    /// Snapping distance in parent units (smaller when the canvas is zoomed in).
    let reach: CGFloat

    init(siblings: [CGRect], parentSize: CGSize, threshold: CGFloat = Snapper.threshold) {
        reach = threshold
        xs = siblings.flatMap { [$0.minX, $0.midX, $0.maxX] } + [0, parentSize.width]
        ys = siblings.flatMap { [$0.minY, $0.midY, $0.maxY] } + [0, parentSize.height]
    }

    private func nearest(_ v: CGFloat, _ cands: [CGFloat]) -> CGFloat? {
        var best: CGFloat? = nil
        for c in cands where abs(c - v) <= reach { if best == nil || abs(c - v) < abs(best! - v) { best = c } }
        return best
    }

    private static func gridded(_ v: CGFloat) -> CGFloat { (v / grid).rounded() * grid }

    /// Snaps a moved frame (size unchanged). Sibling edges win over the grid.
    func snapMove(_ f: CGRect) -> (CGRect, [Guide]) {
        var r = f
        var guides: [Guide] = []
        let xEdges = [f.minX, f.midX, f.maxX]
        if let (edge, target) = xEdges.compactMap({ e in nearest(e, xs).map { (e, $0) } }).min(by: { abs($0.0 - $0.1) < abs($1.0 - $1.1) }) {
            r.origin.x += target - edge
            guides.append(.x(target))
        } else {
            r.origin.x = Snapper.gridded(f.minX)
        }
        let yEdges = [f.minY, f.midY, f.maxY]
        if let (edge, target) = yEdges.compactMap({ e in nearest(e, ys).map { (e, $0) } }).min(by: { abs($0.0 - $0.1) < abs($1.0 - $1.1) }) {
            r.origin.y += target - edge
            guides.append(.y(target))
        } else {
            r.origin.y = Snapper.gridded(f.minY)
        }
        return (r, guides)
    }

    /// Snaps the moving edges of a resized frame.
    func snapResize(_ f: CGRect, left: Bool, right: Bool, top: Bool, bottom: Bool) -> (CGRect, [Guide]) {
        var minX = f.minX, maxX = f.maxX, minY = f.minY, maxY = f.maxY
        var guides: [Guide] = []
        func snap(_ v: CGFloat, _ cands: [CGFloat], _ g: (CGFloat) -> Guide) -> CGFloat {
            if let t = nearest(v, cands) { guides.append(g(t)); return t }
            return Snapper.gridded(v)
        }
        if left { minX = snap(minX, xs, Guide.x) }
        if right { maxX = snap(maxX, xs, Guide.x) }
        if top { minY = snap(minY, ys, Guide.y) }
        if bottom { maxY = snap(maxY, ys, Guide.y) }
        return (CGRect(x: minX, y: minY, width: max(maxX - minX, 4), height: max(maxY - minY, 4)), guides)
    }
}

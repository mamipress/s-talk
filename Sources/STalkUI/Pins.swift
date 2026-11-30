import Foundation
import STalkCore

/// One edge pin: a distance to the parent's edge, or (with `to`) to the facing edge of a sibling.
public struct STUIPin: Equatable {
    public var value: Double
    /// Sibling id; nil = the parent.
    public var to: String?
    public init(_ value: Double, to: String? = nil) { self.value = value; self.to = to }

    init?(json: JSONValue) {
        if let n = json.number { self.init(n); return }
        guard let o = json.object, let id = o["to"]?.string, !id.isEmpty else { return nil }
        self.init(o["gap"]?.number ?? 0, to: id)
    }

    var json: JSONValue {
        guard let t = to else { return .number(STUIPins.rounded(value)) }
        return .object(["gap": .number(STUIPins.rounded(value)), "to": .string(t)])
    }
}

/// Optional constraints of a node (`props.pins`): they replace `anchors` and are built as NSLayoutConstraints.
/// See STAGE5-BUILDER-NOTES for the rules. Design coordinates: top-left origin, like `frame`.
public struct STUIPins: Equatable {
    public enum Edge: String, CaseIterable { case left, right, top, bottom }

    public var left: STUIPin?, right: STUIPin?, top: STUIPin?, bottom: STUIPin?
    /// Offset of the centre from the parent's centre (used when the axis has no edge pin).
    public var centerX: Double?, centerY: Double?
    public var minWidth: Double?, maxWidth: Double?, minHeight: Double?, maxHeight: Double?
    /// Keys this version does not know (kept).
    public var extra: [String: JSONValue] = [:]

    public init() {}

    static let edgeKeys = Edge.allCases.map { $0.rawValue }
    static let numberKeys = ["centerX", "centerY", "minWidth", "maxWidth", "minHeight", "maxHeight"]
    static func rounded(_ v: Double) -> Double { (v * 2).rounded() / 2 }

    public subscript(edge: Edge) -> STUIPin? {
        get { switch edge { case .left: return left; case .right: return right; case .top: return top; case .bottom: return bottom } }
        set { switch edge { case .left: left = newValue; case .right: right = newValue; case .top: top = newValue; case .bottom: bottom = newValue } }
    }

    /// Reads `props.pins`; problems (wrong types) are reported and the key ignored.
    public init?(json: JSONValue, problems: inout [String]) {
        guard let o = json.object else { problems.append("pins must be an object, got \(json.brief)"); return nil }
        for (k, v) in o {
            if let e = Edge(rawValue: k) {
                if let p = STUIPin(json: v) { self[e] = p } else { problems.append("pins.\(k) must be a number or {\"to\": id, \"gap\": n}, got \(v.brief)") }
            } else if STUIPins.numberKeys.contains(k) {
                guard let n = v.number else { problems.append("pins.\(k) must be a number, got \(v.brief)"); continue }
                switch k {
                case "centerX": centerX = n
                case "centerY": centerY = n
                case "minWidth": minWidth = n
                case "maxWidth": maxWidth = n
                case "minHeight": minHeight = n
                default: maxHeight = n
                }
            } else {
                extra[k] = v
            }
        }
    }

    public var json: JSONValue {
        var o = extra
        for e in Edge.allCases { if let p = self[e] { o[e.rawValue] = p.json } }
        let nums: [(String, Double?)] = [("centerX", centerX), ("centerY", centerY), ("minWidth", minWidth), ("maxWidth", maxWidth),
                                         ("minHeight", minHeight), ("maxHeight", maxHeight)]
        for (k, v) in nums { if let v = v { o[k] = .number(STUIPins.rounded(v)) } }
        return .object(o)
    }

    /// Sibling ids the pins refer to.
    public var references: [String] { Edge.allCases.compactMap { self[$0]?.to } }

    // MARK: anchors ↔ pins

    /// Pins that behave like `anchors` for a frame in a parent of the given content size.
    public init(anchors: Set<STUIAnchor>, frame f: CGRect, parent: CGSize) {
        if anchors.contains(.left) { left = STUIPin(f.minX) }
        if anchors.contains(.right) { right = STUIPin(parent.width - f.maxX) }
        if anchors.contains(.top) { top = STUIPin(f.minY) }
        if anchors.contains(.bottom) { bottom = STUIPin(parent.height - f.maxY) }
        if left == nil && right == nil { centerX = f.midX - parent.width / 2 }
        if top == nil && bottom == nil { centerY = f.midY - parent.height / 2 }
    }

    /// The edges pinned (to the parent or a sibling), as anchors.
    public var anchors: Set<STUIAnchor> {
        var a = Set<STUIAnchor>()
        if left != nil { a.insert(.left) }
        if right != nil { a.insert(.right) }
        if top != nil { a.insert(.top) }
        if bottom != nil { a.insert(.bottom) }
        return a
    }

    // MARK: geometry at the design size

    private static func clamp(_ v: CGFloat, _ lo: Double?, _ hi: Double?) -> CGFloat {
        var x = v
        if let h = hi { x = min(x, CGFloat(h)) }
        if let l = lo { x = max(x, CGFloat(l)) }
        return max(x, 1)
    }

    private static func axis(lo: STUIPin?, hi: STUIPin?, center: Double?, minSize: Double?, maxSize: Double?, frameLo: CGFloat, frameSize: CGFloat,
                             parent: CGFloat, sibling: (String) -> (lo: CGFloat, hi: CGFloat)?) -> (CGFloat, CGFloat) {
        let l: CGFloat? = lo.flatMap { p in p.to == nil ? CGFloat(p.value) : sibling(p.to!).map { $0.hi + CGFloat(p.value) } }
        let h: CGFloat? = hi.flatMap { p in p.to == nil ? parent - CGFloat(p.value) : sibling(p.to!).map { $0.lo - CGFloat(p.value) } }
        let size = clamp(frameSize, minSize, maxSize)
        if let l = l, let h = h { return (l, clamp(h - l, minSize, maxSize)) }
        if let l = l { return (l, size) }
        if let h = h { return (h - size, size) }
        if let c = center { return (parent / 2 + CGFloat(c) - size / 2, size) }
        return (frameLo, size)
    }

    /// The frame the pins give at the design size (`frame` supplies what the pins leave open).
    /// `sibling` answers the design frame of a sibling by id.
    public func resolve(frame f: CGRect, parent: CGSize, sibling: (String) -> CGRect?) -> CGRect {
        let (x, w) = STUIPins.axis(lo: left, hi: right, center: centerX, minSize: minWidth, maxSize: maxWidth, frameLo: f.minX, frameSize: f.width,
                                   parent: parent.width) { sibling($0).map { ($0.minX, $0.maxX) } }
        let (y, h) = STUIPins.axis(lo: top, hi: bottom, center: centerY, minSize: minHeight, maxSize: maxHeight, frameLo: f.minY, frameSize: f.height,
                                   parent: parent.height) { sibling($0).map { ($0.minY, $0.maxY) } }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Recomputes the distances so that the pins describe `frame` (the builder: the frame is what the user sees).
    /// Pins to unknown siblings become pins to the parent.
    public mutating func refit(frame f: CGRect, parent: CGSize, sibling: (String) -> CGRect?) {
        func fit(_ p: STUIPin?, parentValue: CGFloat, _ siblingValue: (CGRect) -> CGFloat) -> STUIPin? {
            guard let p = p else { return nil }
            if let id = p.to, let s = sibling(id) { return STUIPin(Double(siblingValue(s)), to: id) }
            return STUIPin(Double(parentValue))
        }
        left = fit(left, parentValue: f.minX) { f.minX - $0.maxX }
        right = fit(right, parentValue: parent.width - f.maxX) { $0.minX - f.maxX }
        top = fit(top, parentValue: f.minY) { f.minY - $0.maxY }
        bottom = fit(bottom, parentValue: parent.height - f.maxY) { $0.minY - f.maxY }
        if centerX != nil { centerX = Double(f.midX - parent.width / 2) }
        if centerY != nil { centerY = Double(f.midY - parent.height / 2) }
    }

    /// The size limits applied to a size.
    public func clamped(_ s: CGSize) -> CGSize {
        CGSize(width: STUIPins.clamp(s.width, minWidth, maxWidth), height: STUIPins.clamp(s.height, minHeight, maxHeight))
    }
}

extension STUINode {
    /// `props.pins`, or nil when absent or malformed.
    public var pins: STUIPins? {
        get {
            guard let v = props["pins"] else { return nil }
            var problems: [String] = []
            return STUIPins(json: v, problems: &problems)
        }
        set { props["pins"] = newValue?.json }
    }
}

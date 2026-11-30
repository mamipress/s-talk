import Foundation

/// A semantic version `major.minor.patch` (numbers only; no pre-release or build suffixes).
public struct STSemVer: Comparable, Hashable, CustomStringConvertible {
    public let major: Int, minor: Int, patch: Int
    public init(_ major: Int, _ minor: Int, _ patch: Int) { self.major = major; self.minor = minor; self.patch = patch }

    /// `1.2.3`, also `v1.2.3` when `allowV` (Git tags). `minimumComponents`: how many parts must be written (missing ones are 0).
    public init?(_ text: String, allowV: Bool = false, minimumComponents: Int = 3) {
        var s = Substring(text)
        if allowV, s.hasPrefix("v") { s = s.dropFirst() }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= minimumComponents, parts.count <= 3 else { return nil }
        var n: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.count <= 9, p.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int(p) else { return nil }
            if p.count > 1 && p.first == "0" { return nil }  // no leading zeros
            n.append(v)
        }
        while n.count < 3 { n.append(0) }
        self.init(n[0], n[1], n[2])
    }

    public var description: String { "\(major).\(minor).\(patch)" }
    public static func < (a: STSemVer, b: STSemVer) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
}

/// A version range of `stalk.json`: `^1.2.0`, `~1.2.0`, `>=1.0` or an exact `1.2.3` (STAGE7-PACKAGES-NOTES).
public struct STVersionRange: Hashable, CustomStringConvertible {
    public enum Kind: Hashable { case caret, tilde, atLeast, exact }
    public let kind: Kind
    public let base: STSemVer
    /// The text as written (kept for messages and round trips).
    public let text: String

    public init?(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        func v(_ s: Substring, _ minimum: Int) -> STSemVer? { STSemVer(String(s), minimumComponents: minimum) }
        if t.hasPrefix("^"), let b = v(t.dropFirst(), 3) { kind = .caret; base = b }
        else if t.hasPrefix("~"), let b = v(t.dropFirst(), 3) { kind = .tilde; base = b }
        else if t.hasPrefix(">="), let b = v(t.dropFirst(2), 1) { kind = .atLeast; base = b }
        else if let b = v(Substring(t), 3) { kind = .exact; base = b }
        else { return nil }
        self.text = text
    }

    /// The smallest version above the range (nil: unbounded).
    var upperBound: STSemVer? {
        switch kind {
        case .atLeast: return nil
        case .exact: return STSemVer(base.major, base.minor, base.patch + 1)
        case .tilde: return STSemVer(base.major, base.minor + 1, 0)
        case .caret:
            // As in npm and Cargo: the left-most non-zero part may not change.
            if base.major > 0 { return STSemVer(base.major + 1, 0, 0) }
            if base.minor > 0 { return STSemVer(0, base.minor + 1, 0) }
            return STSemVer(0, 0, base.patch + 1)
        }
    }

    public func contains(_ v: STSemVer) -> Bool {
        guard v >= base else { return false }
        if let u = upperBound { return v < u }
        return true
    }

    public var description: String { text }
}

/// The version of s-talk itself (one place; STAGE7-PACKAGES-DESIGN 8.6). Compared with the `stalk` range of manifests.
public enum STalkVersion {
    public static let current = STSemVer(0, 5, 0)
    /// What `sys version` answers.
    public static var banner: String { "s-talk \(current)" }
}

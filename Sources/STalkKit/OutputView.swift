import AppKit
import STalkCore

/// Read-only, selectable text pane for Transcript output and error reports.
@MainActor
public final class OutputView: NSTextView {
    static func make() -> (NSScrollView, OutputView) {
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        lm.addTextContainer(container)
        let tv = OutputView(frame: NSRect(x: 0, y: 0, width: 400, height: 120), textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 4, height: 4)
        tv.backgroundColor = .textBackgroundColor
        tv.drawsBackground = true
        tv.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        return (embedInScrollView(tv), tv)
    }

    static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    static func color(_ style: OutputStyle) -> NSColor {
        switch style {
        case .transcript: return .labelColor
        case .error: return .systemRed
        case .warning: return .systemOrange
        case .info: return .secondaryLabelColor
        }
    }

    public func append(_ text: String, style: OutputStyle) {
        guard let ts = textStorage else { return }
        let atEnd = visibleRect.maxY >= bounds.maxY - 4
        ts.append(NSAttributedString(string: text, attributes: [.font: OutputView.font, .foregroundColor: OutputView.color(style)]))
        // Bound the pane so that long-running output cannot grow without limit.
        if ts.length > 400_000 { ts.deleteCharacters(in: NSRange(location: 0, length: ts.length - 300_000)) }
        if atEnd || style == .error { scrollToEndOfDocument(nil) }
    }

    /// Appends an error report. The places of a name collision (`… is defined in both A.st:1 and B.st:2`) become
    /// links that open the file at that line.
    public func appendError(_ e: STError) {
        guard let ts = textStorage else { return }
        let start = ts.length
        append(e.report + "\n", style: .error)
        let collisions = (e as? STNameCollision).map { [$0] + $0.others } ?? []
        guard !collisions.isEmpty, start <= ts.length else { return }
        let ns = ts.string as NSString
        var searchFrom = start
        for c in collisions {
            // Each collision is one line of the report: "<name> is defined in both <a>:<n> and <b>:<m>".
            let found = ns.range(of: " is defined in both ", range: NSRange(location: searchFrom, length: ns.length - searchFrom))
            guard found.location != NSNotFound else { break }
            let lineEnd = NSMaxRange(ns.lineRange(for: found))
            let afterBoth = NSMaxRange(found)
            let firstTail = ":\(c.firstLine)"
            let sep = ns.range(of: firstTail + " and ", range: NSRange(location: afterBoth, length: lineEnd - afterBoth))
            if sep.location != NSNotFound {
                let ra = NSRange(location: afterBoth, length: sep.location + (firstTail as NSString).length - afterBoth)
                ts.addAttribute(.link, value: OutputView.locationURL(c.firstFile, c.firstLine, c.firstColumn), range: ra)
                let bStart = NSMaxRange(sep)
                let tail = ns.range(of: ":\(c.line)", range: NSRange(location: bStart, length: lineEnd - bStart))
                if tail.location != NSNotFound {
                    ts.addAttribute(.link, value: OutputView.locationURL(c.file ?? "", c.line, c.column),
                                    range: NSRange(location: bStart, length: NSMaxRange(tail) - bStart))
                }
            }
            searchFrom = lineEnd
        }
    }

    static let locationScheme = "stalk-location"

    static func locationURL(_ file: String, _ line: Int, _ column: Int) -> URL {
        var c = URLComponents()
        c.scheme = locationScheme
        c.path = file
        c.queryItems = [URLQueryItem(name: "line", value: "\(line)"), URLQueryItem(name: "column", value: "\(column)")]
        return c.url ?? URL(fileURLWithPath: file)
    }

    /// Opens a location link (file, line, column) in the project editor.
    public override func clicked(onLink link: Any, at charIndex: Int) {
        guard let url = link as? URL, url.scheme == OutputView.locationScheme,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { super.clicked(onLink: link, at: charIndex); return }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        STalk.shared.openLocation(file: c.path, line: Int(q["line"] ?? "") ?? 1, column: Int(q["column"] ?? "") ?? 1)
    }

    /// Location links in the pane: (text, file, line) in order (selftests).
    public var locationLinks: [(text: String, file: String, line: Int)] {
        guard let ts = textStorage else { return [] }
        var out: [(String, String, Int)] = []
        ts.enumerateAttribute(.link, in: NSRange(location: 0, length: ts.length)) { v, r, _ in
            guard let url = v as? URL, url.scheme == OutputView.locationScheme, let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
            let line = Int(c.queryItems?.first(where: { $0.name == "line" })?.value ?? "") ?? 0
            out.append(((ts.string as NSString).substring(with: r), c.path, line))
        }
        return out
    }

    /// Clicks the n-th location link (selftests). False if there is none.
    @discardableResult
    public func clickLocationLink(_ n: Int) -> Bool {
        guard let ts = textStorage else { return false }
        var found: (URL, Int)?
        var i = 0
        ts.enumerateAttribute(.link, in: NSRange(location: 0, length: ts.length)) { v, r, stop in
            guard let url = v as? URL, url.scheme == OutputView.locationScheme else { return }
            if i == n { found = (url, r.location); stop.pointee = true }
            i += 1
        }
        guard let f = found else { return false }
        clicked(onLink: f.0, at: f.1)
        return true
    }

    public func clear() { textStorage?.setAttributedString(NSAttributedString()) }

    /// Plain text of the pane (selftests).
    public var plainText: String { textStorage?.string ?? "" }
}

import AppKit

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

    public func clear() { textStorage?.setAttributedString(NSAttributedString()) }

    /// Plain text of the pane (selftests).
    public var plainText: String { textStorage?.string ?? "" }
}

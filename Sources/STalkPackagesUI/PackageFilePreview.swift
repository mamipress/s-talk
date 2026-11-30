import AppKit
import STalkCore
import STalkKit

/// A read-only view of a package file that is not installed yet (a place named by the confirmation sheet).
@MainActor
public final class PackageFilePreview: NSWindowController {
    /// The last preview opened (selftests).
    public static var last: PackageFilePreview?
    let editor: CodeTextView

    static func show(text: String, title: String, line: Int, column: Int) {
        let p = PackageFilePreview(text: text, title: title)
        last = p
        STalk.shared.adopt(p)
        p.showWindow(nil)
        p.select(line: line, column: column)
    }

    init(text: String, title: String) {
        let (scroll, ed) = CodeTextView.make(text: text)
        editor = ed
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        super.init(window: w)
        ed.isEditable = false
        ed.highlightNow()
        scroll.frame = w.contentLayoutRect
        scroll.autoresizingMask = [.width, .height]
        w.contentView = NSView(frame: w.contentLayoutRect)
        w.contentView?.addSubview(scroll)
        w.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func select(line: Int, column: Int) {
        let src = SourceFile(name: "", text: editor.string)
        let start = src.utf16Offset(src.offset(line: line, column: max(column, 1)))
        let ns = editor.string as NSString
        let r = start < ns.length ? ns.lineRange(for: NSRange(location: start, length: 0)) : NSRange(location: ns.length, length: 0)
        editor.setSelectedRange(r)
        editor.scrollRangeToVisible(r)
    }

    /// Selected text (selftests).
    public var selectedText: String { (editor.string as NSString).substring(with: editor.selectedRange()) }
}

import AppKit
import STalkCore

/// Popover showing an `STQuickHelp` next to the code it is about.
@MainActor
final class QuickHelpController: NSViewController, NSPopoverDelegate {
    let help: STQuickHelp
    let popover = NSPopover()
    private(set) var buttons: [NSButton] = []
    /// Opens a URL (replaced by tests).
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    init(_ help: STQuickHelp) {
        self.help = help
        super.init(nibName: nil, bundle: nil)
        popover.contentViewController = self
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static func appleSearchURL(_ term: String) -> URL? {
        var c = URLComponents(string: "https://developer.apple.com/search/")
        c?.queryItems = [URLQueryItem(name: "q", value: term)]
        return c?.url
    }

    override func loadView() {
        let width: CGFloat = 460
        let title = NSTextField(labelWithString: help.title)
        title.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        let subtitle = NSTextField(labelWithString: help.subtitle)
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail

        let body = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.paragraphSpacing = 4
        para.lineBreakMode = .byWordWrapping
        for (k, line) in help.lines.enumerated() {
            let font: NSFont, color: NSColor
            switch line.style {
            case .code: font = .monospacedSystemFont(ofSize: 11, weight: .regular); color = .labelColor
            case .note: font = .systemFont(ofSize: 12); color = .labelColor
            case .comment: font = .monospacedSystemFont(ofSize: 11, weight: .regular); color = .secondaryLabelColor
            case .smalltalk: font = .monospacedSystemFont(ofSize: 11, weight: .regular); color = .systemBrown
            }
            body.append(NSAttributedString(string: line.text + (k + 1 < help.lines.count ? "\n" : ""),
                                           attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para]))
        }
        let text = NSTextField(wrappingLabelWithString: "")
        text.attributedStringValue = body
        text.isSelectable = true
        text.preferredMaxLayoutWidth = width - 28

        func button(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            buttons.append(b)
            return b
        }
        var row: [NSView] = []
        if help.browseClass != nil { row.append(button("Open in Class Browser", #selector(openBrowser(_:)))) }
        if help.sourceFile != nil { row.append(button("Open in Editor", #selector(openEditor(_:)))) }
        if help.appleSearchTerm != nil { row.append(button("Search Apple Documentation", #selector(searchApple(_:)))) }
        let buttonRow = NSStackView(views: row)
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 6

        var views: [NSView] = [title]
        if !help.subtitle.isEmpty { views.append(subtitle) }
        if !help.lines.isEmpty { views.append(text) }
        if !row.isEmpty { views.append(buttonRow) }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        if views.contains(text) { stack.setCustomSpacing(8, after: views[views.firstIndex(of: text)! - 1]) }
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.topAnchor.constraint(equalTo: root.topAnchor), stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            root.widthAnchor.constraint(equalToConstant: width),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: width - 28),
        ])
        view = root
    }

    func show(relativeTo rect: NSRect, of view: NSView) {
        _ = self.view
        self.view.layoutSubtreeIfNeeded()
        popover.contentSize = self.view.fittingSize
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }

    func close() { popover.close() }

    @objc func openBrowser(_ sender: Any?) {
        guard let c = help.browseClass else { return }
        let ref = STCompletionEngine.classRef(named: c)
        let wc = STalk.shared.browse(nil)
        if let r = ref { wc.select(classPointer: r) }
        if let s = help.browseSelector { wc.selectWhenLoaded(method: s, classSide: help.browseClassSide) }
        close()
    }

    @objc func openEditor(_ sender: Any?) {
        guard let f = help.sourceFile else { return }
        STalk.shared.openFile(f, select: help.sourceRange)
        close()
    }

    @objc func searchApple(_ sender: Any?) {
        if let t = help.appleSearchTerm, let u = QuickHelpController.appleSearchURL(t) { openURL(u) }
        close()
    }
}

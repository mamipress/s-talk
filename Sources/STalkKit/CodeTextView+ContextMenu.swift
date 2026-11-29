import AppKit

/// The context menu of every code editor (workspace, project editor, inspector pane) starts with the commands of
/// the Smalltalk menu, so that the selected text can be evaluated where the pointer is.
extension CodeTextView {
    static let contextCommandTag = 0x5354        // marks the items added here

    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        guard !menu.items.contains(where: { $0.tag == CodeTextView.contextCommandTag }) else { return menu }
        let commands: [(String, Selector, String, NSEvent.ModifierFlags)?] = [
            ("Do it", #selector(doIt(_:)), "d", .command),
            ("Print it", #selector(printIt(_:)), "p", .command),
            ("Inspect it", #selector(inspectIt(_:)), "i", .command),
            nil,
            ("Quick Help", #selector(showQuickHelp(_:)), "?", [.control, .command]),
        ]
        var index = 0
        for command in commands {
            let item: NSMenuItem
            if let (title, action, key, modifiers) = command {
                item = NSMenuItem(title: title, action: action, keyEquivalent: key)
                item.keyEquivalentModifierMask = modifiers
                item.target = self
            } else {
                item = .separator()
            }
            item.tag = CodeTextView.contextCommandTag
            menu.insertItem(item, at: index)
            index += 1
        }
        if menu.items.count > index {
            let separator = NSMenuItem.separator()
            separator.tag = CodeTextView.contextCommandTag
            menu.insertItem(separator, at: index)
        }
        return menu
    }
}

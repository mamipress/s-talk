import AppKit
import STalkKit

/// The builder's menus (Arrange, View ▸ zoom) and their keys. The keys are also handled by the builder window
/// itself, so they work in host apps that do not show these menus.
@MainActor
enum BuilderMenus {
    struct Key { let chars: String; let mods: NSEvent.ModifierFlags }

    static func arrow(_ code: Int) -> String { String(UnicodeScalar(UInt16(code))!) }

    static let arrangeKeys: [ArrangeCommand: Key] = [
        .alignLeft: Key(chars: arrow(NSLeftArrowFunctionKey), mods: [.command, .control]),
        .alignRight: Key(chars: arrow(NSRightArrowFunctionKey), mods: [.command, .control]),
        .alignTop: Key(chars: arrow(NSUpArrowFunctionKey), mods: [.command, .control]),
        .alignBottom: Key(chars: arrow(NSDownArrowFunctionKey), mods: [.command, .control]),
        .alignHorizontalCenters: Key(chars: "c", mods: [.command, .control]),
        .alignVerticalCenters: Key(chars: "m", mods: [.command, .control]),
        .distributeHorizontally: Key(chars: "h", mods: [.command, .control]),
        .distributeVertically: Key(chars: "v", mods: [.command, .control]),
        .sameWidth: Key(chars: "w", mods: [.command, .control, .option]),
        .sameHeight: Key(chars: "h", mods: [.command, .control, .option]),
    ]

    static func item(_ title: String, _ action: Selector, _ key: Key?) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key?.chars ?? "")
        i.keyEquivalentModifierMask = key?.mods ?? []
        return i
    }

    static func arrangeItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        for c in ArrangeCommand.allCases {
            if c == .alignTop || c == .distributeHorizontally || c == .sameWidth { items.append(.separator()) }
            let i = item(c.title, #selector(BuilderWindowController.arrangeAction(_:)), arrangeKeys[c])
            i.identifier = NSUserInterfaceItemIdentifier(c.rawValue)
            i.image = NSImage(systemSymbolName: c.symbol, accessibilityDescription: nil)
            items.append(i)
        }
        return items
    }

    static func arrangeMenu() -> NSMenu {
        let m = NSMenu(title: "Arrange")
        for i in arrangeItems() { m.addItem(i) }
        m.addItem(.separator())
        m.addItem(item("Duplicate", #selector(BuilderWindowController.duplicate(_:)), nil))
        m.addItem(.separator())
        m.addItem(item("Add Tab", #selector(BuilderWindowController.addTabAction(_:)), nil))
        m.addItem(item("Delete Tab", #selector(BuilderWindowController.removeTabAction(_:)), nil))
        m.addItem(item("Move Tab Left", #selector(BuilderWindowController.moveTabLeftAction(_:)), nil))
        m.addItem(item("Move Tab Right", #selector(BuilderWindowController.moveTabRightAction(_:)), nil))
        return m
    }

    static func viewMenu() -> NSMenu {
        let m = NSMenu(title: "View")
        m.addItem(item("Zoom In", #selector(BuilderWindowController.zoomIn(_:)), Key(chars: "+", mods: .command)))
        m.addItem(item("Zoom Out", #selector(BuilderWindowController.zoomOut(_:)), Key(chars: "-", mods: .command)))
        m.addItem(item("Actual Size", #selector(BuilderWindowController.zoomActualSize(_:)), Key(chars: "0", mods: .command)))
        return m
    }

    static func install() {
        STalkMenus.extraMenus.append { viewMenu() }
        STalkMenus.extraMenus.append { arrangeMenu() }
    }
}

extension BuilderWindowController: NSMenuItemValidation {
    /// Handles the arrange and zoom keys; answers false for other keys.
    func performCommandKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if mods == .command || mods == [.command, .shift] {
            switch chars {
            case "+", "=", ";": if chars != ";" || mods.contains(.shift) { zoomIn(nil); return true }
            case "-": if mods == .command { zoomOut(nil); return true }
            case "0": if mods == .command { zoomActualSize(nil); return true }
            default: break
            }
            return false
        }
        for (cmd, key) in BuilderMenus.arrangeKeys where key.chars == chars && key.mods == mods {
            arrange(cmd)
            return true
        }
        return false
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(arrangeAction(_:)):
            return item.identifier.flatMap { ArrangeCommand(rawValue: $0.rawValue) }.map { canArrange($0) } ?? false
        case #selector(duplicate(_:)), #selector(delete(_:)):
            return selection.contains { !$0.isRoot }
        case #selector(addTabAction(_:)):
            return tabContext != nil
        case #selector(removeTabAction(_:)):
            return tabContext?.tab != nil
        case #selector(moveTabLeftAction(_:)), #selector(moveTabRightAction(_:)):
            guard let c = tabContext, let t = c.tab, let i = c.tabView.children.firstIndex(where: { $0 === t }) else { return false }
            return item.action == #selector(moveTabLeftAction(_:)) ? i > 0 : i < c.tabView.children.count - 1
        default:
            return true
        }
    }
}

import AppKit
import STalkCore
import STalkUI

/// Copy, cut, paste and duplicate. Copied nodes travel as JSON on the general pasteboard (also as plain text),
/// so they can be pasted into another builder window.
extension BuilderWindowController {
    public func duplicateSelection() {
        let copies = uiDocument.duplicate(selection.filter { !$0.isRoot })
        if copies.isEmpty { NSSound.beep() } else { select(copies) }
    }

    /// Top-level nodes of the selection (a selected child of a selected container travels inside it).
    private var copyable: [STUINode] {
        selection.filter { n in !n.isRoot && !selection.contains { o in o !== n && n.isDescendant(of: o) } }
    }

    @discardableResult
    public func copySelection() -> Bool {
        let nodes = copyable
        guard !nodes.isEmpty else { NSSound.beep(); return false }
        let text = JSONWriter.write(.array(nodes.map { $0.json }))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .stuiNodes)
        pb.setString(text, forType: .string)
        pasteState = (pb.changeCount, "", 0)
        report("copied \(nodes.count == 1 ? nodes[0].id : "\(nodes.count) components")")
        return true
    }

    public func cutSelection() {
        if copySelection() { deleteSelection(name: "Cut") }
    }

    /// Nodes on the pasteboard: the builder's own type, or text that is a JSON array of nodes.
    static func pasteboardNodes() -> [JSONValue]? {
        let pb = NSPasteboard.general
        guard let s = pb.string(forType: .stuiNodes) ?? pb.string(forType: .string), let arr = (try? JSONParser.parse(s))?.array,
              !arr.isEmpty, arr.allSatisfy({ $0["kind"]?.string != nil }) else { return nil }
        return arr
    }

    /// Where a paste goes: the selected container if it accepts the nodes (a TabView: its shown tab), otherwise
    /// the nearest ancestor that does; the window when nothing fits.
    func pasteTarget(for kinds: [String]) -> STUINode? {
        func accepts(_ n: STUINode) -> Bool {
            guard let comp = STUIRegistry.shared.component(n.kind) else { return false }
            return kinds.allSatisfy { comp.accepts(child: $0) }
        }
        var candidate: STUINode? = selection.count == 1 ? selection.first : selection.first?.parent
        if let c = candidate, c.kind == "TabView", !accepts(c), let tab = shownTab(of: c) { candidate = tab }
        while let c = candidate {
            if accepts(c) { return c }
            candidate = c.parent
        }
        return accepts(uiDocument.root) ? uiDocument.root : nil
    }

    @discardableResult
    public func pasteNodes() -> [STUINode] {
        guard let arr = BuilderWindowController.pasteboardNodes() else { report("nothing to paste"); NSSound.beep(); return [] }
        let kinds = arr.compactMap { $0["kind"]?.string }
        guard let target = pasteTarget(for: kinds) else {
            report("cannot paste \(Set(kinds).sorted().joined(separator: ", ")) here")
            NSSound.beep()
            return []
        }
        let change = NSPasteboard.general.changeCount
        pasteState = (change, target.id, pasteState.change == change && pasteState.target == target.id ? pasteState.step + 1 : 1)
        let copies = uiDocument.paste(arr, into: target, step: pasteState.step)
        if copies.isEmpty { NSSound.beep() } else {
            select(copies)
            report("pasted \(copies.map { $0.id }.joined(separator: ", ")) into \(target.id)")
        }
        return copies
    }

    /// ⌘A: the siblings of the selection (the children of the window when the window is selected).
    public func selectAllSiblings() {
        let first = selection.first ?? uiDocument.root
        let parent = first.isRoot ? first : (first.parent ?? uiDocument.root)
        select(parent.children)
    }
}

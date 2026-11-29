import AppKit

/// Answer to "save before closing?".
public enum STCloseChoice { case save, discard, cancel }

@MainActor
enum CloseConfirmation {
    /// Asks with an alert, or with `override` (tests) when given.
    static func ask(message: String, informative: String, saveTitle: String, override: ((String) -> STCloseChoice)?) -> STCloseChoice {
        if let o = override { return o(message) }
        let a = NSAlert()
        a.messageText = message
        a.informativeText = informative
        a.addButton(withTitle: saveTitle)
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Don't Save")
        switch a.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertThirdButtonReturn: return .discard
        default: return .cancel
        }
    }
}

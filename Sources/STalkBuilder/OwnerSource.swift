import Foundation
import STalkCore

public struct OwnerSourceError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// Conservative edits of an owner class file: insert a method stub or instance variable names, never reformat or
/// drop text. Each edit is checked by parsing the result; if the file does not parse (before or after), nothing changes.
public enum OwnerSource {
    /// Default owner class for a `.stui` file: `Counter.stui` → `CounterController`.
    public static func defaultOwner(forFile path: String) -> String {
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var name = base.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        if name.isEmpty || name.first!.isNumber { name = "UI" + name }
        name = name.prefix(1).uppercased() + name.dropFirst()
        return name.hasSuffix("Controller") ? name : name + "Controller"
    }

    /// Default selector for a node's event: `incrementButton` → `incrementButtonClicked:` (action),
    /// `nameField` + `changed` → `nameFieldChanged:`.
    public static func defaultSelector(id: String, event: String) -> String {
        let suffix = event == "action" ? "Clicked" : event.prefix(1).uppercased() + event.dropFirst()
        return id + suffix + ":"
    }

    /// `incrementButtonClicked:` → `incrementButtonClicked: sender`; `a:b:` → `a: arg1 b: arg2`; unary unchanged.
    public static func methodPattern(_ selector: String) -> String {
        let parts = selector.split(separator: ":", omittingEmptySubsequences: true)
        guard selector.hasSuffix(":") else { return selector }
        if parts.count == 1 { return "\(parts[0]): sender" }
        return parts.enumerated().map { "\($0.element): arg\($0.offset + 1)" }.joined(separator: " ")
    }

    /// A new class file.
    public static func template(owner: String, slots: [String], methods: [(selector: String, comment: String)], uiFile: String,
                                protocols: [String] = []) -> String {
        var t = "NSObject subclass: \(owner) [\n    \"Owner of \(uiFile): outlets are instance variables, actions are methods.\"\n"
        t += "    | " + slots.joined(separator: " ") + (slots.isEmpty ? "" : " ") + "|\n"
        for p in protocols { t += "    <protocol: \(p)>\n" }
        for m in methods { t += "\n" + stub(m.selector, comment: m.comment) }
        t += "]\n"
        return t
    }

    static func stub(_ selector: String, comment: String) -> String {
        "    \(methodPattern(selector)) [\n        \"\(comment.replacingOccurrences(of: "\"", with: "'"))\"\n    ]\n"
    }

    static func findClass(_ text: String, _ name: String, file: String) throws -> STOutlineClass {
        let (classes, error) = STOutline.parse(text, name: file)
        if let e = error { throw OwnerSourceError(message: "\(file) does not parse (\(e.effectiveMessageText)); not edited") }
        guard let c = classes.first(where: { $0.name == name && !$0.isExtension }) else {
            throw OwnerSourceError(message: "\(file) does not define the class \(name)")
        }
        return c
    }

    /// Classes defined in a source text (names), or nil if it does not parse.
    public static func definedClasses(_ text: String) -> [String]? {
        let (classes, error) = STOutline.parse(text)
        return error == nil ? classes.filter { !$0.isExtension }.map { $0.name } : nil
    }

    /// Ensures the class has an instance method for `selector`; appends a stub before the class's closing bracket.
    public static func ensureMethod(_ text: String, className: String, selector: String, comment: String, file: String = "file") throws -> (text: String, inserted: Bool) {
        let c = try findClass(text, className, file: file)
        if c.methods.contains(where: { $0.selector == selector && !$0.isClassSide }) { return (text, false) }
        let ns = text as NSString
        var close = NSMaxRange(c.range) - 1
        while close > c.range.location && ns.character(at: close) != 93 /* ] */ { close -= 1 }
        guard ns.character(at: close) == 93 else { throw OwnerSourceError(message: "cannot find the end of class \(className) in \(file)") }
        let lineStart = ns.lineRange(for: NSRange(location: close, length: 0)).location
        let before = ns.substring(with: NSRange(location: lineStart, length: close - lineStart))
        let insertion: String
        let at: Int
        if before.trimmingCharacters(in: .whitespaces).isEmpty {
            // The closing bracket starts its line: add a blank line and the stub above it.
            let prevBlank = lineStart >= 2 && ns.substring(with: NSRange(location: lineStart - 2, length: 2)) == "\n\n"
            insertion = (prevBlank ? "" : "\n") + stub(selector, comment: comment)
            at = lineStart
        } else {
            insertion = "\n" + stub(selector, comment: comment)
            at = close
        }
        let result = ns.replacingCharacters(in: NSRange(location: at, length: 0), with: insertion)
        let check = try findClass(result, className, file: file)
        guard check.methods.contains(where: { $0.selector == selector && !$0.isClassSide }) else {
            throw OwnerSourceError(message: "could not insert #\(selector) into \(file) safely; not edited")
        }
        return (result, true)
    }

    /// Ensures the class declares the given instance variables (adds the missing names to its first `| ... |`
    /// declaration, or adds one after the class comment).
    public static func ensureSlots(_ text: String, className: String, slots: [String], file: String = "file") throws -> (text: String, added: [String]) {
        let c = try findClass(text, className, file: file)
        var missing: [String] = []
        for s in slots where !c.slotNames.contains(s) && !missing.contains(s) { missing.append(s) }
        if missing.isEmpty { return (text, []) }
        let ns = text as NSString
        let result: String
        if let decl = c.slotDeclarations.first {
            let closeBar = NSMaxRange(decl) - 1
            let prev = ns.character(at: closeBar - 1)
            let names = missing.joined(separator: " ")
            let insertion = prev == 32 /* space */ ? names + " " : (closeBar - 1 == decl.location ? " " + names + " " : " " + names)
            result = ns.replacingCharacters(in: NSRange(location: closeBar, length: 0), with: insertion)
        } else {
            let anchor = c.commentEnd ?? c.bodyStart
            let line = ns.lineRange(for: NSRange(location: anchor, length: 0))
            let rest = ns.substring(with: NSRange(location: anchor, length: NSMaxRange(line) - anchor))
            if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Own line after the opening bracket (or the class comment).
                let endsWithNewline = rest.hasSuffix("\n")
                let insertion = (endsWithNewline ? "" : "\n") + "    | " + missing.joined(separator: " ") + " |\n"
                result = ns.replacingCharacters(in: NSRange(location: NSMaxRange(line), length: 0), with: insertion)
            } else {
                result = ns.replacingCharacters(in: NSRange(location: anchor, length: 0), with: " | " + missing.joined(separator: " ") + " |")
            }
        }
        let check = try findClass(result, className, file: file)
        guard missing.allSatisfy({ check.slotNames.contains($0) }) else {
            throw OwnerSourceError(message: "could not add instance variables to \(file) safely; not edited")
        }
        return (result, missing)
    }

    // MARK: protocols

    /// Protocols declared by `<protocol: Name>` pragmas in the class body (not inside methods, comments or strings).
    static func declaredProtocols(_ text: String, _ c: STOutlineClass) -> [(name: String, range: NSRange)] {
        let ns = text as NSString
        let start = c.bodyStart, end = NSMaxRange(c.range)
        guard start < end else { return [] }
        var chars = [unichar](repeating: 0, count: end - start)
        ns.getCharacters(&chars, range: NSRange(location: start, length: end - start))
        // Blank out methods, comments and strings so that only class-level text is searched.
        func blank(_ a: Int, _ b: Int) { for i in max(a, 0)..<min(b, chars.count) { chars[i] = 32 } }
        for m in c.methods { blank(m.range.location - start, NSMaxRange(m.range) - start) }
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == 36 /* $x */ { blank(i, i + 2); i += 2; continue }
            if ch == 34 || ch == 39 {
                var j = i + 1
                while j < chars.count && chars[j] != ch { j += 1 }
                blank(i, j + 1)
                i = j + 1
                continue
            }
            i += 1
        }
        let masked = String(utf16CodeUnits: chars, count: chars.count)
        guard let re = try? NSRegularExpression(pattern: "<\\s*protocol:\\s*([A-Za-z_][A-Za-z0-9_]*)\\s*>") else { return [] }
        return re.matches(in: masked, range: NSRange(location: 0, length: chars.count)).map { m in
            ((masked as NSString).substring(with: m.range(at: 1)), NSRange(location: m.range.location + start, length: m.range.length))
        }
    }

    /// Ensures the class declares the given protocols with `<protocol: Name>` pragmas (needed for the method types
    /// of data sources and delegates). Missing ones are added on their own lines after the existing pragmas, else
    /// after the instance variable declaration, else after the class comment or the opening bracket.
    public static func ensureProtocols(_ text: String, className: String, protocols: [String], file: String = "file") throws -> (text: String, added: [String]) {
        let c = try findClass(text, className, file: file)
        let declared = declaredProtocols(text, c)
        var missing: [String] = []
        for p in protocols where !declared.contains(where: { $0.name == p }) && !missing.contains(p) { missing.append(p) }
        if missing.isEmpty { return (text, []) }
        let ns = text as NSString
        // The element the pragmas go after, and whether it starts its line (then its indentation is reused).
        let element: NSRange? = declared.last?.range ?? c.slotDeclarations.last
        let anchor = element.map { NSMaxRange($0) } ?? c.commentEnd ?? c.bodyStart
        let line = ns.lineRange(for: NSRange(location: anchor, length: 0))
        let rest = ns.substring(with: NSRange(location: anchor, length: NSMaxRange(line) - anchor))
        var indent = "    "
        if let e = element {
            let lead = ns.substring(with: NSRange(location: line.location, length: e.location - line.location))
            if lead.allSatisfy({ $0 == " " || $0 == "\t" }) { indent = lead }
        }
        let result: String
        if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rest.hasSuffix("\n") {
            let insertion = missing.map { indent + "<protocol: \($0)>\n" }.joined()
            result = ns.replacingCharacters(in: NSRange(location: NSMaxRange(line), length: 0), with: insertion)
        } else {
            result = ns.replacingCharacters(in: NSRange(location: anchor, length: 0), with: missing.map { " <protocol: \($0)>" }.joined())
        }
        let check = try findClass(result, className, file: file)
        let now = declaredProtocols(result, check).map { $0.name }
        guard missing.allSatisfy({ now.contains($0) }), check.methods.map({ $0.selector }) == c.methods.map({ $0.selector }), check.slotNames == c.slotNames else {
            throw OwnerSourceError(message: "could not add <protocol:> to \(file) safely; not edited")
        }
        return (result, missing)
    }
}

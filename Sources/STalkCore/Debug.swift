import Foundation

/// Introspection helpers used by the test runner.
public enum STDebug {
    /// Token kinds and texts, e.g. ["keyword:at:", "integer:1"].
    public static func tokens(_ text: String) throws -> [String] {
        try Lexer(SourceFile(name: "tokens", text: text)).tokenize().dropLast().map { "\($0.kind):\($0.text)" }
    }

    /// S-expression rendering of the parsed AST (unresolved).
    public static func parse(_ text: String) throws -> String {
        let interp = STInterpreter()
        let unit = try Parser(SourceFile(name: "parse", text: text)).parseUnit()
        var parts: [String] = []
        if !unit.temps.isEmpty { parts.append("(temps " + unit.temps.joined(separator: " ") + ")") }
        parts += unit.statements.map { dump($0, interp) }
        return parts.joined(separator: " ")
    }

    /// Like parse, but after variable resolution and inlining (inlined sends are marked with !).
    public static func compile(_ text: String) throws -> String {
        let interp = STInterpreter()
        let unit = try interp.compile(text, name: "compile")
        return unit.statements.flatMap { $0.statements }.map { dump($0, interp) }.joined(separator: " ")
    }

    static func dump(_ n: Node, _ I: STInterpreter) -> String {
        switch n {
        case let l as LiteralNode: return I.printString(l.value)
        case let v as VariableNode:
            switch v.ref {
            case .temp(let d, let i): return "\(v.name)@\(d).\(i)"
            default: return v.name
            }
        case let a as AssignNode: return "(:= \(dump(a.target, I)) \(dump(a.value, I)))"
        case let m as MessageNode:
            let mark = m.inline == .none ? "" : "!"
            return "(\(mark)\(m.site.selector) " + ([dump(m.receiver, I)] + m.args.map { dump($0, I) }).joined(separator: " ") + ")"
        case let c as CascadeNode:
            return "(cascade \(dump(c.receiver, I)) " + c.parts.map { p in
                "(" + ([p.site.selector] + p.args.map { dump($0, I) }).joined(separator: " ") + ")"
            }.joined(separator: " ") + ")"
        case let b as BlockNode:
            return "(block (" + b.params.joined(separator: " ") + ") (" + b.temps.joined(separator: " ") + ")" +
                b.body.map { " " + dump($0, I) }.joined() + ")"
        case let r as ReturnNode: return "(^ \(dump(r.value, I)))"
        case let a as ArrayNode: return "(array" + a.elements.map { " " + dump($0, I) }.joined() + ")"
        case let d as DictNode: return "(dict" + d.pairs.map { " (\(dump($0.0, I)) \(dump($0.1, I)))" }.joined() + ")"
        case let c as ClassDefNode:
            var head: String
            switch c.kind {
            case .subclass(let s, _): head = "(class \(c.name) < \(s)"
            case .extend: head = "(extend \(c.name)"
            case .classExtend: head = "(extend \(c.name) class"
            }
            if let cm = c.comment { head += " (comment '\(cm)')" }
            if !c.slots.isEmpty { head += " (slots " + c.slots.map { $0.name }.joined(separator: " ") + ")" }
            if !c.protocols.isEmpty { head += " (protocols " + c.protocols.map { $0.name }.joined(separator: " ") + ")" }
            for v in c.classVars { head += " (classvar \(v.name) \(dump(v.initializer, I)))" }
            for m in c.methods {
                head += " (\(m.isClassSide ? "+" : "-")\(m.selector)" + (m.params.isEmpty ? "" : " (" + m.params.joined(separator: " ") + ")") +
                    (m.types.map { " <types: \($0)>" } ?? "") + (m.temps.isEmpty ? "" : " (temps " + m.temps.joined(separator: " ") + ")") +
                    m.body.map { " " + dump($0, I) }.joined() + ")"
            }
            return head + ")"
        default: return "?"
        }
    }
}

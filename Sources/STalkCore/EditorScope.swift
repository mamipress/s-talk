import Foundation

/// What is in scope at a text position, found from the bracket structure alone (works on text that does
/// not parse yet). Used by the editor's completion and quick help; nothing is evaluated.
public struct STEditorScope {
    /// Enclosing class definition or extension, if any.
    public var className: String?
    /// Superclass named by `Super subclass: Name [` (nil for extensions).
    public var superclassName: String?
    /// The position is inside a class-side method (`Name class >> sel [`, or a `Name class extend [` body).
    public var isClassSide = false
    public var isInMethod = false
    /// Selector of the enclosing method.
    public var methodSelector: String?
    /// Instance variables declared in the enclosing class body (`| a b |`, anywhere in the body).
    public var instanceVariables: [String] = []
    /// Class variables declared in the enclosing class body (`Name := value.`).
    public var classVariables: [String] = []
    /// Method arguments and parameters of the enclosing blocks.
    public var arguments: [String] = []
    /// Temporaries of the enclosing method, blocks and of the top level.
    public var temporaries: [String] = []
    /// Methods defined in the enclosing class body.
    public var methods: [(selector: String, isClassSide: Bool)] = []

    private final class Frame {
        enum Kind { case classBody, method, block, other }
        let kind: Kind
        var args: [String] = []
        var temps: [String] = []
        var name: String?, superName: String?
        var classSide = false
        var selector: String?
        var ivars: [String] = [], classVars: [String] = []
        var methods: [(selector: String, isClassSide: Bool)] = []
        init(_ k: Kind) { kind = k }
    }

    /// Scope at a UTF-16 offset. `tokens` come from `STEditorTokens.scan` (comments are ignored).
    public static func at(_ offset: Int, in allTokens: [STEditorToken]) -> STEditorScope {
        let t = allTokens.filter { $0.kind != .comment && !$0.isUnterminated }
        let n = t.count
        func kind(_ i: Int) -> STEditorTokenKind? { i >= 0 && i < n ? t[i].kind : nil }
        func text(_ i: Int) -> String { i >= 0 && i < n ? t[i].text : "" }
        func isBin(_ i: Int, _ s: String) -> Bool { kind(i) == .binary && text(i) == s }
        func pragmaEnd(_ i: Int) -> Int? {
            guard isBin(i, "<"), kind(i + 1) == .keyword else { return nil }
            var j = i + 2
            while j < n && !isBin(j, ">") && kind(j) != .rbracket && j < i + 6 { j += 1 }
            return isBin(j, ">") ? j + 1 : nil
        }
        /// `| a b |` starting at i: the names and the index after the closing bar.
        func barList(_ i: Int) -> ([String], Int)? {
            guard kind(i) == .bar else { return nil }
            var j = i + 1
            var names: [String] = []
            while kind(j) == .identifier { names.append(text(j)); j += 1 }
            guard kind(j) == .bar else { return nil }
            return (names, j + 1)
        }

        var stack: [Frame] = []
        var topTemps: [String] = []
        var snapshot: [Frame]? = nil
        var snapshotTop: [String] = []
        var i = 0
        while i <= n {
            if snapshot == nil, i == n || t[i].location >= offset {
                snapshot = stack
                snapshotTop = topTemps
                // Keep scanning only to complete the enclosing class body (later ivars and methods).
                if !stack.contains(where: { $0.kind == .classBody }) { break }
            }
            if i == n { break }
            if let snap = snapshot, let body = snap.first(where: { $0.kind == .classBody }), !stack.contains(where: { $0 === body }) { break }

            if stack.isEmpty {
                if kind(i) == .identifier {
                    var f: Frame? = nil
                    var next = i
                    if kind(i + 1) == .keyword && text(i + 1) == "subclass:" && kind(i + 2) == .identifier && kind(i + 3) == .lbracket {
                        f = Frame(.classBody); f!.name = text(i + 2); f!.superName = text(i); next = i + 4
                    } else if kind(i + 1) == .identifier && text(i + 1) == "extend" && kind(i + 2) == .lbracket {
                        f = Frame(.classBody); f!.name = text(i); next = i + 3
                    } else if kind(i + 1) == .identifier && text(i + 1) == "class" && kind(i + 2) == .identifier && text(i + 2) == "extend" && kind(i + 3) == .lbracket {
                        f = Frame(.classBody); f!.name = text(i); f!.classSide = true; next = i + 4
                    }
                    if let f = f { stack.append(f); i = next; continue }
                }
                // Top-level temporaries: a bar list at the start of a statement.
                if kind(i) == .bar, i == 0 || kind(i - 1) == .period, let (names, e) = barList(i) { topTemps += names; i = e; continue }
            } else if let body = stack.last, body.kind == .classBody {
                if let e = pragmaEnd(i) { i = e; continue }
                if let (names, e) = barList(i) { body.ivars += names; i = e; continue }
                if kind(i) == .identifier && kind(i + 1) == .assign { body.classVars.append(text(i)); i += 2; continue }
                var j = i
                var classSide = body.classSide
                if kind(j) == .identifier && kind(j + 1) == .identifier && text(j + 1) == "class" && isBin(j + 2, ">>") { j += 3; classSide = true }
                var selector: String? = nil
                var params: [String] = []
                if kind(j) == .identifier && kind(j + 1) == .lbracket { selector = text(j); j += 1 }
                else if kind(j) == .binary && kind(j + 1) == .identifier && kind(j + 2) == .lbracket { selector = text(j); params = [text(j + 1)]; j += 2 }
                else if kind(j) == .keyword {
                    var k = j
                    var sel = ""
                    while kind(k) == .keyword && kind(k + 1) == .identifier { sel += text(k); params.append(text(k + 1)); k += 2 }
                    if kind(k) == .lbracket && !sel.isEmpty { selector = sel; j = k } else { params = [] }
                }
                if let sel = selector {
                    let m = Frame(.method)
                    m.args = params; m.classSide = classSide; m.selector = sel
                    body.methods.append((sel, classSide))
                    var k = j + 1
                    while true {
                        if let e = pragmaEnd(k) { k = e; continue }
                        if let (names, e) = barList(k) { m.temps += names; k = e; continue }
                        break
                    }
                    stack.append(m)
                    i = k
                    continue
                }
            }
            switch kind(i) {
            case .lbracket:
                let b = Frame(stack.isEmpty || stack.last!.kind == .classBody ? .other : .block)
                var k = i + 1
                // Block parameters `:a :b |` and temporaries `| t |`.
                while kind(k) == .colon && kind(k + 1) == .identifier { b.args.append(text(k + 1)); k += 2 }
                if !b.args.isEmpty, kind(k) == .bar { k += 1 }
                if let (names, e) = barList(k) { b.temps += names; k = e }
                stack.append(b)
                i = k
                continue
            case .byteArrayStart:
                stack.append(Frame(.other))
            case .rbracket:
                if !stack.isEmpty { stack.removeLast() }
            default: break
            }
            i += 1
        }

        var s = STEditorScope()
        let frames = snapshot ?? stack
        s.temporaries = snapshotTop
        for f in frames {
            switch f.kind {
            case .classBody:
                s.className = f.name; s.superclassName = f.superName; s.isClassSide = f.classSide
                s.instanceVariables = f.ivars; s.classVariables = f.classVars; s.methods = f.methods
            case .method:
                s.isInMethod = true; s.isClassSide = f.classSide; s.methodSelector = f.selector
                s.arguments += f.args; s.temporaries += f.temps
            case .block, .other:
                s.arguments += f.args; s.temporaries += f.temps
            }
        }
        return s
    }
}

// MARK: - what the interpreter knows, for editor tools

extension STIntrospection {
    /// Kinds of literal receivers an editor can recognise without evaluating anything.
    public enum LiteralKind { case string, number, symbol, array, dictionary, block, boolean, nilValue, byteArray }

    private static func kind(_ l: LiteralKind) -> Kind {
        switch l {
        case .string: return .string
        case .number: return .number
        case .symbol: return .symbol
        case .array: return .array
        case .dictionary: return .dictionary
        case .block: return .block
        case .boolean: return .boolean
        case .nilValue: return .nilKind
        case .byteArray: return .object
        }
    }

    private static func name(_ k: Kind) -> String {
        switch k {
        case .nilKind: return "nil"
        case .boolean: return "Boolean"
        case .number: return "Number"
        case .string: return "String"
        case .symbol: return "Symbol"
        case .block: return "Block"
        case .array: return "Array"
        case .dictionary: return "Dictionary"
        case .set: return "Set"
        case .klass: return "Class"
        case .structValue: return "struct value"
        case .error: return "Error"
        case .ref: return "Ref"
        case .pointer: return "Pointer"
        case .association: return "Association"
        case .cfunction: return "C function"
        case .objcBlock: return "ObjC block"
        case .sys: return "sys"
        case .transcript: return "Transcript"
        case .smalltalk: return "Smalltalk"
        case .context: return "Context"
        case .exceptionSet: return "ExceptionSet"
        case .object: return "any object"
        }
    }

    /// Selectors of the s-talk primitives a live value answers (its kind's table plus the generic object table).
    /// Looks at the value's class only; sends nothing to it.
    public static func primitiveSelectors(of value: AnyObject?) -> [String] { Primitives.selectors(for: kindOf(value)) }

    /// Selectors of the s-talk primitives for a literal of the given kind.
    public static func primitiveSelectors(ofLiteral l: LiteralKind) -> [String] { Primitives.selectors(for: kind(l)) }

    /// Selectors of the primitives that instances of a class answer (the kind follows from the class, as in `kindOf`).
    public static func primitiveSelectors(forInstancesOf cls: AnyClass) -> [String] {
        let table: [(AnyClass, Kind)] = [
            (NSNumber.self, .number), (NSString.self, .string), (STSymbol.self, .symbol), (STBlock.self, .block), (NSArray.self, .array),
            (NSDictionary.self, .dictionary), (NSSet.self, .set), (NSValue.self, .structValue), (STError.self, .error), (STRef.self, .ref),
            (STPointer.self, .pointer), (STAssociation.self, .association), (STCFunction.self, .cfunction), (STSys.self, .sys),
            (STTranscript.self, .transcript), (STSmalltalk.self, .smalltalk), (STContextRef.self, .context), (STExceptionSet.self, .exceptionSet),
        ]
        for (c, k) in table where isSubclass(cls, of: c) { return Primitives.selectors(for: k) }
        return Primitives.selectors(for: .object)
    }

    /// Every primitive selector of every kind (sorted, unique).
    public static let allPrimitiveSelectors: [String] = {
        var all = Set<String>()
        for t in Primitives.tables { all.formUnion(t.keys) }
        return all.sorted()
    }()

    /// Names of the receiver kinds that have a primitive for the selector ("Array", "String", "any object", ...).
    public static func primitiveKinds(for selector: String) -> [String] {
        var out: [String] = []
        for (raw, t) in Primitives.tables.enumerated() where t[selector] != nil {
            if let k = Kind(rawValue: raw) { out.append(name(k)) }
        }
        return out
    }

    /// Whether the value's kind has a primitive for the selector.
    public static func isPrimitive(_ selector: String, of value: AnyObject?) -> Bool { Primitives.lookup(kindOf(value), selector) != nil }
}

extension STInterpreter {
    /// Names of the workspace variables that have been assigned.
    public var workspaceVariableNames: [String] { workspace.values.filter { $0.defined }.map { $0.name }.sorted() }
    /// Names of the globals (`sys`, `Transcript`, `Smalltalk`, host globals).
    public var globalNames: [String] { globals.values.filter { $0.defined }.map { $0.name }.sorted() }
    /// The value of a defined global; `found` is false when there is no such global.
    public func globalValue(_ name: String) -> (found: Bool, value: AnyObject?) {
        guard let b = globals[name], b.defined else { return (false, nil) }
        return (true, b.value)
    }
    /// Whether a workspace variable has been assigned.
    public func hasWorkspaceVariable(_ name: String) -> Bool { workspace[name]?.defined == true }
}

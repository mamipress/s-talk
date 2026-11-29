import Foundation
import STalkCore
import STShim

/// One completion candidate.
public struct STCompletionItem {
    public enum Kind { case local, instanceVariable, pseudoVariable, workspaceVariable, global, smalltalkClass, objcClass, primitive, smalltalkMethod, objcMethod, other }
    /// Shown in the list and matched against the typed prefix (`setObject:forKey:`).
    public var label: String
    /// Inserted text. `‹name›` marks a placeholder (Tab moves to the next one).
    public var insertion: String
    /// Short note shown next to the label (declaring class, "s-talk primitive", ...).
    public var detail: String
    public var kind: Kind

    public init(label: String, insertion: String? = nil, detail: String = "", kind: Kind = .other) {
        self.label = label; self.insertion = insertion ?? label; self.detail = detail; self.kind = kind
    }
}

/// What is known about the receiver of the message being completed, without evaluating anything.
public struct STCompletionReceiver {
    /// "NSString class", "an NSMutableArray", "a String literal"; empty when unknown.
    public var summary = ""
    public var isKnown = false
    /// Class whose methods apply (for a class-side receiver the class itself; its metaclass is searched).
    var classRef: Runtime.ClassRef?
    var isClassSide = false
    var primitives: [String] = []
    /// Methods of the class being edited (from the editor text, possibly not accepted yet).
    var editedMethods: [String] = []
}

/// Where the caret is and what is being typed.
public struct STCompletionRequest {
    public enum Position { case expression, message, symbol }
    public let position: Position
    /// Identifier characters before the caret.
    public let prefix: String
    /// Range the chosen completion replaces (the prefix).
    public let replaceRange: NSRange
    public let receiver: STCompletionReceiver
    public let scope: STEditorScope
    /// True if a space must be inserted before the completion (`foo)|`).
    public let needsLeadingSpace: Bool
}

/// Extension point: additional completion sources (SDK constants, enum cases, C functions, ...).
/// Called on the main thread for every request; must be fast and must not evaluate user code.
/// Return only items whose label matches `request.prefix` (see `STCompletionEngine.matches`).
public protocol STCompletionProvider: AnyObject {
    func completions(for request: STCompletionRequest) -> [STCompletionItem]
}

/// Candidate computation for the code editors. No UI; nothing is evaluated: only the text, the live values of
/// workspace variables / globals (their class is read, no message is sent) and the ObjC runtime are consulted.
@MainActor
public enum STCompletionEngine {
    /// Registered extra sources. Their items are listed after s-talk's own.
    public private(set) static var providers: [STCompletionProvider] = []

    public static func addProvider(_ p: STCompletionProvider) { providers.append(p) }
    public static func removeProvider(_ p: STCompletionProvider) { providers.removeAll { $0 === p } }

    private final class ClosureProvider: STCompletionProvider {
        let body: (STCompletionRequest) -> [STCompletionItem]
        init(_ b: @escaping (STCompletionRequest) -> [STCompletionItem]) { body = b }
        func completions(for request: STCompletionRequest) -> [STCompletionItem] { body(request) }
    }

    /// Registers a closure as a source. Answers the provider (for `removeProvider`).
    @discardableResult
    public static func addProvider(_ body: @escaping (STCompletionRequest) -> [STCompletionItem]) -> STCompletionProvider {
        let p = ClosureProvider(body)
        providers.append(p)
        return p
    }

    /// Case-insensitive prefix match used for all candidates.
    public static func matches(_ label: String, prefix: String) -> Bool {
        prefix.isEmpty || label.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
    }

    /// Starts building the runtime index (class names, selectors) in the background if it is not there yet.
    public static func warmUp(_ done: (() -> Void)? = nil) { CompletionIndex.shared.ensureLoaded(done) }
    public static var isIndexLoaded: Bool { CompletionIndex.shared.isLoaded }

    static let pseudoVariables = ["self", "super", "nil", "true", "false", "thisContext"]

    // MARK: request

    /// Analyses the text around the caret. Nil inside comments and strings.
    /// `selfObject` is what `self` means outside class definitions (the inspected object in an inspector).
    public static func request(text fullText: String, caret: Int, selfObject: AnyObject? = nil) -> STCompletionRequest? {
        guard caret >= 0, caret <= (fullText as NSString).length else { return nil }
        let text = clip(fullText, around: caret)
        let all = STEditorTokens.scan(text)
        let ns = text as NSString
        // Inside a comment or a string: nothing to complete.
        for t in all where t.location < caret && (t.isUnterminated || caret < t.end) {
            if t.kind == .comment || t.kind == .string || t.kind == .character { return nil }
            if t.kind == .symbol && t.isUnterminated { return nil }
        }
        let toks = all.filter { $0.kind != .comment }
        var prefix = ""
        var replace = NSRange(location: caret, length: 0)
        var position: STCompletionRequest.Position? = nil
        // Index of the token before the text being completed.
        var prev = toks.lastIndex { $0.end <= caret } ?? -1
        if let i = toks.firstIndex(where: { $0.location < caret && caret <= $0.end }) {
            let t = toks[i]
            switch t.kind {
            case .identifier:
                prefix = ns.substring(with: NSRange(location: t.location, length: caret - t.location))
                replace = NSRange(location: t.location, length: caret - t.location)
                prev = i - 1
            case .keyword where caret < t.end:
                prefix = ns.substring(with: NSRange(location: t.location, length: caret - t.location))
                replace = NSRange(location: t.location, length: caret - t.location)
                prev = i - 1
            case .symbol where ns.character(at: t.location + 1) != 39 /* ' */:
                prefix = ns.substring(with: NSRange(location: t.location + 1, length: caret - t.location - 1))
                replace = NSRange(location: t.location + 1, length: caret - t.location - 1)
                position = .symbol
                prev = i - 1
            default:
                if caret < t.end { prev = i - 1 }
            }
        }
        let scope = STEditorScope.at(replace.location, in: all)
        if position == .symbol {
            return STCompletionRequest(position: .symbol, prefix: prefix, replaceRange: replace, receiver: STCompletionReceiver(), scope: scope, needsLeadingSpace: false)
        }
        func endsOperand(_ i: Int) -> Bool {
            guard i >= 0 else { return false }
            switch toks[i].kind {
            case .identifier, .number, .string, .symbol, .character, .rparen, .rbracket, .rbrace: return true
            default: return false
            }
        }
        var receiver = STCompletionReceiver()
        if prev >= 0 && toks[prev].kind == .semicolon {
            position = .message      // cascade: the receiver is not worked out
        } else if endsOperand(prev) {
            position = .message
            receiver = self.receiver(toks, prev, scope: scope, selfObject: selfObject, endsOperand: endsOperand)
        } else {
            position = .expression
        }
        let space = position == .message && replace.length == 0 && caret > 0
            && !CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(ns.character(at: caret - 1)) ?? " ")
        return STCompletionRequest(position: position!, prefix: prefix, replaceRange: replace, receiver: receiver, scope: scope, needsLeadingSpace: space)
    }

    /// The text up to a little behind a position: what follows far behind does not matter for completion or
    /// quick help (only the rest of the statement and, roughly, of the class body), and lexing it costs time.
    static func clip(_ text: String, around offset: Int, tail: Int = 6000) -> String {
        let ns = text as NSString
        guard ns.length > offset + tail else { return text }
        return ns.substring(to: ns.rangeOfComposedCharacterSequence(at: offset + tail).location)
    }

    /// The class object with a name (Smalltalk-defined or ObjC). No message is sent to it.
    static func classRef(named name: String) -> Runtime.ClassRef? {
        guard let first = name.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) || first == "_" else { return nil }
        return name.withCString { objc_lookUpClass($0) }.map { Runtime.ref($0) }
    }

    private static func isPrivateName(_ n: String) -> Bool { n.hasPrefix("_") || n.hasPrefix("NSTaggedPointer") || n.hasPrefix("NSCF") }

    /// Name for display: private cluster subclasses are shown as their public superclass (__NSArrayM -> NSMutableArray).
    static func publicName(_ ref: Runtime.ClassRef) -> String {
        let real = Runtime.name(ref)
        for c in Runtime.superclassChain(ref) {
            let n = Runtime.name(c)
            if !isPrivateName(n) {
                // Toll-free bridged CF classes sit under the mutable class whether or not the instance is mutable.
                if real.hasPrefix("__NSCF"), n.hasPrefix("NSMutable") { return "NS" + n.dropFirst(9) }
                return n
            }
        }
        return real
    }

    /// Display name of the class of a value (no message is sent).
    static func publicClassName(of v: AnyObject?) -> String {
        guard let o = v else { return "nil" }
        if o === kCFBooleanTrue || o === kCFBooleanFalse { return "Boolean" }
        if object_isClass(o) { return Runtime.name(Unmanaged.passUnretained(o).toOpaque()) + " class" }
        return object_getClass(o).map { publicName(Runtime.ref($0)) } ?? "?"
    }

    /// "a" or "an"; a prefix of capitals is read letter by letter (an NSString, a UIView, an EdCounter).
    static func article(_ name: String) -> String {
        let chars = Array(name)
        guard let f = chars.first else { return "a" }
        let spelled = chars.count > 1 && f.isUppercase && chars[1].isUppercase
        return (spelled ? "AEFHILMNORSX" : "AEIOUaeiou").contains(f) ? "an" : "a"
    }

    private static func instanceReceiver(_ ref: Runtime.ClassRef, sample: AnyObject?) -> STCompletionReceiver {
        var r = STCompletionReceiver()
        r.isKnown = true
        r.classRef = ref
        let name = publicName(ref)
        r.summary = article(name) + " " + name
        r.primitives = sample.map { STIntrospection.primitiveSelectors(of: $0) }
            ?? STIntrospection.primitiveSelectors(forInstancesOf: unsafeBitCast(ref, to: AnyClass.self))
        return r
    }

    private static func classReceiver(_ ref: Runtime.ClassRef) -> STCompletionReceiver {
        var r = STCompletionReceiver()
        r.isKnown = true
        r.classRef = ref
        r.isClassSide = true
        r.summary = Runtime.name(ref) + " class"
        r.primitives = STIntrospection.primitiveSelectors(of: NSObject.self)
        return r
    }

    private static func valueReceiver(_ v: AnyObject?) -> STCompletionReceiver {
        guard let o = v else { return literalReceiver(.nilValue, "nil") }
        if object_isClass(o) { return classReceiver(Unmanaged.passUnretained(o).toOpaque()) }
        guard let c = object_getClass(o) else { return STCompletionReceiver() }
        return instanceReceiver(Runtime.ref(c), sample: o)
    }

    private static func literalReceiver(_ k: STIntrospection.LiteralKind, _ what: String) -> STCompletionReceiver {
        var r = STCompletionReceiver()
        r.isKnown = true
        r.summary = what
        r.primitives = STIntrospection.primitiveSelectors(ofLiteral: k)
        let cls: String?
        switch k {
        case .string: cls = "NSString"
        case .number: cls = "NSNumber"
        case .array: cls = "NSArray"
        case .dictionary: cls = "NSDictionary"
        case .symbol: cls = "STSymbol"
        case .block: cls = "STBlock"
        case .byteArray: cls = "NSData"
        case .boolean, .nilValue: cls = nil
        }
        r.classRef = cls.flatMap { n in n.withCString { objc_lookUpClass($0) } }.map { Runtime.ref($0) }
        return r
    }

    /// The receiver ending at token `p`.
    private static func receiver(_ toks: [STEditorToken], _ p: Int, scope: STEditorScope, selfObject: AnyObject?,
                                 endsOperand: (Int) -> Bool) -> STCompletionReceiver {
        let t = toks[p]
        let I = STalk.shared.interpreter
        /// The kind of the bracket that the closing bracket at `p` matches.
        func opener() -> STEditorTokenKind? {
            var depth = 0
            var k = p - 1
            while k >= 0 {
                switch toks[k].kind {
                case .rparen, .rbracket, .rbrace: depth += 1
                case .lparen, .lbracket, .lbrace, .literalArrayStart, .dictStart, .byteArrayStart:
                    if depth == 0 { return toks[k].kind }
                    depth -= 1
                default: break
                }
                k -= 1
            }
            return nil
        }
        func editedClass(classSide: Bool, superclass: Bool) -> STCompletionReceiver {
            guard let name = superclass ? scope.superclassName ?? scope.className.flatMap({ classRef(named: $0) }).flatMap({ Runtime.superclass($0) }).map({ Runtime.name($0) })
                    : scope.className else { return STCompletionReceiver() }
            var r: STCompletionReceiver
            if let ref = classRef(named: name) {
                r = classSide ? classReceiver(ref) : instanceReceiver(ref, sample: nil)
            } else {
                // Not defined yet (never accepted): only what the text says.
                r = STCompletionReceiver()
                r.isKnown = true
                r.summary = classSide ? name + " class" : article(name) + " " + name
                r.primitives = STIntrospection.primitiveSelectors(of: classSide ? NSObject.self : NSObject())
                if !superclass, let sup = scope.superclassName.flatMap({ classRef(named: $0) }) { r.classRef = sup; r.isClassSide = classSide }
            }
            if !superclass { r.editedMethods = scope.methods.filter { $0.isClassSide == classSide }.map { $0.selector } }
            return r
        }
        switch t.kind {
        case .string, .character: return literalReceiver(.string, "a String literal")
        case .number: return literalReceiver(.number, "a Number literal")
        case .symbol: return literalReceiver(.symbol, "a Symbol literal")
        case .rbracket:
            switch opener() {
            case .lbracket: return literalReceiver(.block, "a Block")
            case .byteArrayStart: return literalReceiver(.byteArray, "a byte array literal")
            default: return STCompletionReceiver()
            }
        case .rparen: return opener() == .literalArrayStart ? literalReceiver(.array, "an Array literal") : STCompletionReceiver()
        case .rbrace:
            switch opener() {
            case .lbrace: return literalReceiver(.array, "an Array")
            case .dictStart: return literalReceiver(.dictionary, "a Dictionary literal")
            default: return STCompletionReceiver()
            }
        case .identifier:
            let name = t.text
            if endsOperand(p - 1) {
                // `Class new`, `Class alloc`, `Class alloc init`: an instance of the class.
                var q = p - 1
                if name == "init", q >= 0, toks[q].kind == .identifier, toks[q].text == "alloc" { q -= 1 }
                else if name != "new" && name != "alloc" { return STCompletionReceiver() }
                guard q >= 0, toks[q].kind == .identifier, !endsOperand(q - 1) else { return STCompletionReceiver() }
                let cn = toks[q].text
                if scope.arguments.contains(cn) || scope.temporaries.contains(cn) || I.hasWorkspaceVariable(cn) || I.globalValue(cn).found { return STCompletionReceiver() }
                return classRef(named: cn).map { instanceReceiver($0, sample: nil) } ?? STCompletionReceiver()
            }
            switch name {
            case "self":
                if scope.className != nil { return editedClass(classSide: scope.isClassSide, superclass: false) }
                return valueReceiver(selfObject)
            case "super":
                return scope.className != nil ? editedClass(classSide: scope.isClassSide, superclass: true) : STCompletionReceiver()
            case "nil": return literalReceiver(.nilValue, "nil")
            case "true", "false": return literalReceiver(.boolean, "a Boolean")
            case "thisContext": return STCompletionReceiver()
            default: break
            }
            if scope.arguments.contains(name) || scope.temporaries.contains(name) || scope.instanceVariables.contains(name) || scope.classVariables.contains(name) {
                return STCompletionReceiver()
            }
            if scope.className == nil, I.hasWorkspaceVariable(name) { return valueReceiver(I.workspaceValue(name)) }
            let g = I.globalValue(name)
            if g.found { return valueReceiver(g.value) }
            if let ref = classRef(named: name) { return classReceiver(ref) }
            return STCompletionReceiver()
        default:
            return STCompletionReceiver()
        }
    }

    // MARK: candidates

    /// Completions at a caret position (nil request: none).
    public static func completions(text: String, caret: Int, selfObject: AnyObject? = nil) -> (request: STCompletionRequest?, items: [STCompletionItem]) {
        guard let r = request(text: text, caret: caret, selfObject: selfObject) else { return (nil, []) }
        return (r, completions(for: r))
    }

    public static func completions(for r: STCompletionRequest) -> [STCompletionItem] {
        var items: [STCompletionItem]
        switch r.position {
        case .expression: items = names(r)
        case .message: items = selectors(r, placeholders: true)
        case .symbol: items = selectors(r, placeholders: false)
        }
        // Exact-case prefix matches first; otherwise the order of the sources is kept.
        if !r.prefix.isEmpty {
            let exact = items.filter { $0.label.hasPrefix(r.prefix) }
            let other = items.filter { !$0.label.hasPrefix(r.prefix) }
            items = exact + other
        }
        var seen = Set<String>()
        items = items.filter { seen.insert($0.label).inserted }
        for p in providers {
            for i in p.completions(for: r) where seen.insert(i.label).inserted { items.append(i) }
        }
        if r.needsLeadingSpace { for i in items.indices { items[i].insertion = " " + items[i].insertion } }
        return items
    }

    private static func sorted(_ names: [String]) -> [String] {
        names.sorted { $0.caseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Variables, globals and class names.
    private static func names(_ r: STCompletionRequest) -> [STCompletionItem] {
        let I = STalk.shared.interpreter
        let p = r.prefix
        var out: [STCompletionItem] = []
        func add(_ names: [String], _ detail: String, _ kind: STCompletionItem.Kind) {
            for n in names where matches(n, prefix: p) && n != p { out.append(STCompletionItem(label: n, detail: detail, kind: kind)) }
        }
        add(Array(r.scope.temporaries.reversed()), "temporary", .local)
        add(Array(r.scope.arguments.reversed()), "argument", .local)
        var ivars = r.scope.instanceVariables
        var classVars = r.scope.classVariables
        // Inherited slots and class variables of classes that are already defined.
        var cls = (r.scope.superclassName ?? r.scope.className).flatMap { classRef(named: $0) }
        while let c = cls {
            if let info = STClassRegistry.shared.info(address: c) {
                ivars += info.ownSlotNames.filter { !ivars.contains($0) }
                classVars += info.classVariableNames.filter { !classVars.contains($0) }
            }
            cls = Runtime.superclass(c)
        }
        if !r.scope.isClassSide { add(ivars, "instance variable", .instanceVariable) }
        add(classVars, "class variable", .instanceVariable)
        add(pseudoVariables, "pseudo-variable", .pseudoVariable)
        if r.scope.className == nil {
            for n in I.workspaceVariableNames where matches(n, prefix: p) && n != p {
                out.append(STCompletionItem(label: n, detail: "workspace variable: " + publicClassName(of: I.workspaceValue(n)), kind: .workspaceVariable))
            }
        }
        for n in I.globalNames where matches(n, prefix: p) && n != p {
            out.append(STCompletionItem(label: n, detail: "global: " + publicClassName(of: I.globalValue(n).value), kind: .global))
        }
        let st = STClassRegistry.shared.allInfos.filter { $0.isSmalltalkDefined }.map { $0.name }
        add(sorted(st), "Smalltalk class", .smalltalkClass)
        // ObjC classes only once something is typed (there are tens of thousands).
        if !p.isEmpty {
            CompletionIndex.shared.ensureLoaded()
            let stSet = Set(st)
            for n in CompletionIndex.shared.classNames(prefix: p, limit: 400) where !stSet.contains(n) && n != p {
                out.append(STCompletionItem(label: n, detail: "class", kind: .objcClass))
            }
        }
        return out
    }

    /// Methods found for a class: own and inherited, nearest class first.
    static func methods(of ref: Runtime.ClassRef, classSide: Bool) -> [(selector: String, declaredBy: Runtime.ClassRef, types: String)] {
        var out: [(String, Runtime.ClassRef, String)] = []
        var seen = Set<String>()
        let start = classSide ? Runtime.metaclass(ref) : ref
        guard let s = start else { return [] }
        // A method of a private subclass is attributed to the nearest public class that also has it.
        var privateAt: [String: Int] = [:]
        for c in Runtime.superclassChain(s) {
            let priv = isPrivateName(Runtime.name(c))
            for m in Runtime.methods(c) {
                if seen.insert(m.selector).inserted {
                    if priv { privateAt[m.selector] = out.count }
                    out.append((m.selector, c, m.types))
                } else if !priv, let i = privateAt.removeValue(forKey: m.selector) {
                    out[i] = (m.selector, c, m.types)
                }
            }
        }
        return out
    }

    private static func isIdentifierSelector(_ s: String) -> Bool {
        guard let f = s.unicodeScalars.first else { return false }
        return CharacterSet.letters.contains(f) || f == "_"
    }

    private static func selectors(_ r: STCompletionRequest, placeholders: Bool) -> [STCompletionItem] {
        let p = r.prefix
        var out: [STCompletionItem] = []
        var seen = Set<String>()
        func add(_ sel: String, _ detail: String, _ kind: STCompletionItem.Kind, types: String? = nil) {
            guard isIdentifierSelector(sel), matches(sel, prefix: p), !(sel.hasPrefix("_") && !p.hasPrefix("_")), seen.insert(sel).inserted else { return }
            out.append(STCompletionItem(label: sel, insertion: placeholders ? insertion(for: sel, types: types) : sel, detail: detail, kind: kind))
        }
        let rc = r.receiver
        if r.position == .message && rc.isKnown {
            for s in rc.editedMethods { add(s, "defined in this class", .smalltalkMethod) }
            for s in rc.primitives { add(s, "s-talk primitive", .primitive) }
            if let ref = rc.classRef {
                for m in methods(of: ref, classSide: rc.isClassSide) {
                    let owner = publicName(m.declaredBy)
                    let st = STClassRegistry.shared.info(address: classOf(m.declaredBy))?.method(m.selector, classSide: rc.isClassSide) != nil
                    add(m.selector, st ? owner + " (Smalltalk)" : owner, st ? .smalltalkMethod : .objcMethod, types: st ? nil : m.types)
                }
            }
            return out.sorted { $0.label.caseInsensitiveCompare($1.label) == .orderedAscending }
        }
        // Unknown receiver (or a symbol literal): everything that starts with the prefix.
        for s in r.scope.methods.map({ $0.selector }) { add(s, "defined in this class", .smalltalkMethod) }
        for info in STClassRegistry.shared.allInfos {
            for m in info.methods { add(m.selector, info.name + " (Smalltalk)", .smalltalkMethod) }
        }
        for s in STIntrospection.allPrimitiveSelectors { add(s, "s-talk primitive", .primitive) }
        guard !p.isEmpty else { return out }
        let index = CompletionIndex.shared
        index.ensureLoaded()
        for s in index.selectors(prefix: p, limit: 400) {
            guard !seen.contains(s) else { continue }
            let impls = index.implementors(of: s)
            var detail = ""
            if let first = impls.min(by: { Runtime.name($0.cls).count < Runtime.name($1.cls).count }) {
                detail = Runtime.name(first.cls) + (impls.count > 1 ? " +\(impls.count - 1)" : "")
            }
            add(s, detail, .objcMethod)
        }
        return out
    }

    /// The class a method list entry belongs to (a metaclass maps back to its class).
    static func classOf(_ ref: Runtime.ClassRef) -> Runtime.ClassRef {
        guard st_class_is_metaclass(ref) else { return ref }
        return Runtime.name(ref).withCString { objc_lookUpClass($0) }.map { Runtime.ref($0) } ?? ref
    }

    // MARK: insertion text

    private static let blockWords: Set<String> = ["block", "handler", "completion", "true", "false", "nil", "absent", "present", "empty", "do", "collect",
                                                  "select", "reject", "detect", "repeat", "ensure", "curtailed", "into", "action"]
    private static let wordNames: [String: String] = ["at": "index", "put": "value", "with": "object", "to": "stop", "from": "start", "by": "step",
                                                      "for": "key", "in": "collection", "of": "object", "on": "target", "and": "block", "or": "block"]

    /// Placeholder name for the argument of one keyword part (`forKey` -> "key").
    static func placeholderName(part: String, type: String?) -> String {
        if let t = type {
            if t.hasPrefix("@?") { return "block" }
            if t == "B" { return "flag" }
            if t == ":" { return "selector" }
            if t == "#" { return "class" }
            if t.hasPrefix("{CGRect") { return "rect" }
            if t.hasPrefix("{CGPoint") { return "point" }
            if t.hasPrefix("{CGSize") { return "size" }
            if t.hasPrefix("{_NSRange") { return "range" }
        }
        // Last camel-case word of the part.
        var words: [String] = []
        var cur = ""
        for ch in part {
            if ch.isUppercase, !cur.isEmpty, cur.last?.isUppercase == false { words.append(cur); cur = "" }
            cur.append(ch)
        }
        if !cur.isEmpty { words.append(cur) }
        let last = (words.last ?? part).lowercased()
        if blockWords.contains(last) { return "block" }
        if let n = wordNames[last] { return n }
        return words.count > 1 ? last : "value"
    }

    /// `setObject:forKey:` -> `setObject: ‹object› forKey: ‹key›`; unary selectors as they are.
    public static func insertion(for selector: String, types: String? = nil) -> String {
        guard selector.contains(":") else { return selector }
        let parts = selector.split(separator: ":").map(String.init)
        var argTypes: [String] = []
        if let t = types { let all = TypeDecoder.split(t); if all.count > 3 { argTypes = Array(all[3...]) } }
        return parts.enumerated().map { k, part in
            "\(part): ‹\(placeholderName(part: part, type: k < argTypes.count ? argTypes[k] : nil))›"
        }.joined(separator: " ")
    }

    /// The next (or previous) `‹placeholder›` after (before) a position, within reach of a completion.
    public static func placeholder(in text: NSString, from location: Int, forward: Bool = true) -> NSRange? {
        let reach = 2000
        let search = forward ? NSRange(location: location, length: min(reach, text.length - location))
                             : NSRange(location: max(0, location - reach), length: location - max(0, location - reach))
        guard search.length > 0 else { return nil }
        let open = text.range(of: "‹", options: forward ? [] : .backwards, range: search)
        guard open.location != NSNotFound else { return nil }
        let rest = NSRange(location: open.location, length: min(text.length - open.location, 80))
        let close = text.range(of: "›", options: [], range: rest)
        guard close.location != NSNotFound else { return nil }
        let r = NSRange(location: open.location, length: NSMaxRange(close) - open.location)
        return text.substring(with: r).contains("\n") ? nil : r
    }
}

import Foundation
import STalkCore

/// What s-talk knows locally about the selector, class or variable at a text position.
/// Nothing here is written documentation: signatures come from the ObjC runtime, the rest from s-talk itself.
public struct STQuickHelp {
    public enum Style { case code, note, comment, smalltalk }
    public struct Line {
        public let text: String
        public let style: Style
    }
    /// The selector, class or variable name.
    public var title = ""
    /// "selector", "class", "workspace variable", ...
    public var subtitle = ""
    public var lines: [Line] = []
    /// Range of the word(s) the help is about.
    public var range = NSRange(location: 0, length: 0)
    /// Class (and method) for "Open in Class Browser".
    public var browseClass: String?
    public var browseSelector: String?
    public var browseClassSide = false
    /// Source of a Smalltalk-defined method or class, for "Open in Editor".
    public var sourceFile: String?
    public var sourceRange: NSRange?
    /// Term for "Search Apple Documentation" (nil for things that are not Apple's).
    public var appleSearchTerm: String?

    public var plainText: String { ([title, subtitle] + lines.map { $0.text }).joined(separator: "\n") }

    mutating func add(_ text: String, _ style: Style = .note) { lines.append(Line(text: text, style: style)) }
}

@MainActor
public enum STQuickHelpEngine {
    /// Help for the token at (or ending at) a UTF-16 offset. Nil for whitespace, literals and unknown names.
    public static func help(text fullText: String, at offset: Int, selfObject: AnyObject? = nil) -> STQuickHelp? {
        guard offset >= 0, offset <= (fullText as NSString).length else { return nil }
        let text = STCompletionEngine.clip(fullText, around: offset)
        let all = STEditorTokens.scan(text)
        let toks = all.filter { $0.kind != .comment && !$0.isUnterminated }
        guard let i = toks.firstIndex(where: { $0.location <= offset && offset < $0.end }) ?? toks.firstIndex(where: { $0.end == offset }) else { return nil }
        let t = toks[i]
        let scope = STEditorScope.at(t.location, in: all)
        func endsOperand(_ k: Int) -> Bool {
            guard k >= 0 else { return false }
            switch toks[k].kind {
            case .identifier, .number, .string, .symbol, .character, .rparen, .rbracket, .rbrace: return true
            default: return false
            }
        }
        /// Receiver of a message whose first selector part is token `k`.
        func receiver(before k: Int, keyword: Bool) -> STCompletionReceiver {
            guard k > 0, let r = STCompletionEngine.request(text: text, caret: toks[k].location, selfObject: selfObject), r.position == .message else { return STCompletionReceiver() }
            // `a + b foo: c` sends foo: to the sum, not to b.
            if keyword, k >= 2, toks[k - 2].kind == .binary { return STCompletionReceiver() }
            return r.receiver
        }
        switch t.kind {
        case .keyword:
            let atBody = scope.className != nil && !scope.isInMethod
            var parts = [i]
            if atBody {
                // Method header: `part: arg part: arg [`.
                var k = i
                while k >= 2, toks[k - 1].kind == .identifier, toks[k - 2].kind == .keyword { k -= 2; parts.insert(k, at: 0) }
                k = i
                while k + 2 < toks.count, toks[k + 1].kind == .identifier, toks[k + 2].kind == .keyword { k += 2; parts.append(k) }
                var h = selectorHelp(parts.map { toks[$0].text }.joined(), receiver: STCompletionReceiver(), scope: scope, definedHere: true)
                h.range = NSUnionRange(toks[parts.first!].range, toks[parts.last!].range)
                return h
            }
            // Keyword parts of one message: same nesting depth, up to a statement or cascade boundary.
            func walk(_ step: Int) {
                var depth = 0
                var k = i + step
                while k >= 0 && k < toks.count {
                    let kind = toks[k].kind
                    let opens = kind == .lparen || kind == .lbracket || kind == .lbrace || kind == .literalArrayStart || kind == .dictStart || kind == .byteArrayStart
                    let closes = kind == .rparen || kind == .rbracket || kind == .rbrace
                    if (step > 0 && opens) || (step < 0 && closes) { depth += 1 }
                    else if (step > 0 && closes) || (step < 0 && opens) { if depth == 0 { return }; depth -= 1 }
                    else if depth == 0 {
                        if kind == .period || kind == .semicolon || kind == .assign || kind == .caret { return }
                        if kind == .keyword { if step > 0 { parts.append(k) } else { parts.insert(k, at: 0) } }
                    }
                    k += step
                }
            }
            walk(-1); walk(1)
            var h = selectorHelp(parts.map { toks[$0].text }.joined(), receiver: receiver(before: parts[0], keyword: true), scope: scope, definedHere: false)
            h.range = t.range
            return h
        case .binary:
            var h = selectorHelp(t.text, receiver: STCompletionReceiver(), scope: scope, definedHere: false)
            h.range = t.range
            return h
        case .symbol:
            guard !t.text.isEmpty else { return nil }
            var h = selectorHelp(t.text, receiver: STCompletionReceiver(), scope: scope, definedHere: false)
            h.range = t.range
            return h
        case .identifier:
            let atBody = scope.className != nil && !scope.isInMethod
            if atBody, i + 1 < toks.count, toks[i + 1].kind == .lbracket, !(i > 0 && toks[i - 1].kind == .keyword) {
                var h = selectorHelp(t.text, receiver: STCompletionReceiver(), scope: scope, definedHere: true)   // unary method header
                h.range = t.range
                return h
            }
            if endsOperand(i - 1) && !atBody {
                var h = selectorHelp(t.text, receiver: receiver(before: i, keyword: false), scope: scope, definedHere: false)
                h.range = t.range
                return h
            }
            var h = nameHelp(t.text, scope: scope, selfObject: selfObject)
            h?.range = t.range
            return h
        default:
            return nil
        }
    }

    // MARK: names

    private static func nameHelp(_ name: String, scope: STEditorScope, selfObject: AnyObject?) -> STQuickHelp? {
        let I = STalk.shared.interpreter
        var h = STQuickHelp()
        h.title = name
        func describe(_ v: AnyObject?) -> String {
            guard let o = v else { return "nil" }
            return object_isClass(o) ? "the class " + SafeDisplay.className(o) : "an instance of " + STCompletionEngine.publicClassName(of: o)
        }
        switch name {
        case "self":
            h.subtitle = "pseudo-variable"
            if let c = scope.className { h.add("The receiver: " + (scope.isClassSide ? "the class \(c)" : "an instance of \(c)") + ".") }
            else { h.add("The receiver of the evaluation: " + describe(selfObject) + ".") }
            return h
        case "super":
            h.subtitle = "pseudo-variable"
            h.add("The receiver, with method lookup starting in the superclass" + (scope.superclassName.map { " (\($0))" } ?? "") + ".")
            return h
        case "nil", "true", "false", "thisContext":
            h.subtitle = "pseudo-variable"
            return h
        default: break
        }
        if scope.arguments.contains(name) { h.subtitle = "argument"; return h }
        if scope.temporaries.contains(name) { h.subtitle = "temporary variable"; return h }
        if scope.instanceVariables.contains(name) { h.subtitle = "instance variable" + (scope.className.map { " of \($0)" } ?? ""); return h }
        if scope.classVariables.contains(name) { h.subtitle = "class variable" + (scope.className.map { " of \($0)" } ?? ""); return h }
        if scope.className == nil, I.hasWorkspaceVariable(name) {
            let v = I.workspaceValue(name)
            h.subtitle = "workspace variable"
            h.add("Holds " + describe(v) + ".")
            if let o = v, !object_isClass(o), let c = object_getClass(o) { h.browseClass = STCompletionEngine.publicName(Runtime.ref(c)) }
            return h
        }
        let g = I.globalValue(name)
        if g.found {
            h.subtitle = "global"
            h.add("Holds " + describe(g.value) + ".")
            return h
        }
        if let ref = STCompletionEngine.classRef(named: name) { return classHelp(ref) }
        return nil
    }

    static func classHelp(_ ref: Runtime.ClassRef) -> STQuickHelp {
        var h = STQuickHelp()
        let chain = Runtime.superclassChain(ref).map { Runtime.name($0) }
        h.title = chain[0]
        h.browseClass = chain[0]
        let info = STClassRegistry.shared.info(address: ref)
        if let info = info, info.isSmalltalkDefined {
            h.subtitle = "class defined in Smalltalk"
            h.add(info.sourcePath.map { "Source: " + $0 } ?? "Defined in a workspace (no file).")
            if let c = info.comment, !c.isEmpty { h.add("\"" + c + "\"", .comment) }
            h.add("instance variables: " + (info.allSlotNames.isEmpty ? "(none)" : info.allSlotNames.joined(separator: " ")), .code)
            if !info.classVariableNames.isEmpty { h.add("class variables: " + info.classVariableNames.joined(separator: " "), .code) }
            h.sourceFile = info.sourcePath
        } else {
            h.subtitle = "Objective-C class"
            h.add("Image: " + Runtime.imageDisplayName(Runtime.image(ref)))
            h.appleSearchTerm = chain[0]
        }
        h.add("superclass chain: " + chain.joined(separator: " → "), .code)
        if let info = info, !info.methods.isEmpty {
            let sels = info.methods.map { ($0.isClassSide ? "+" : "-") + $0.selector }
            h.add((info.isSmalltalkDefined ? "Smalltalk methods: " : "Smalltalk extensions: ") + sels.prefix(24).joined(separator: " ") + (sels.count > 24 ? " …" : ""), .smalltalk)
        }
        return h
    }

    // MARK: selectors

    /// First `"comment"` of a method source.
    static func firstComment(_ source: String) -> String? {
        STEditorTokens.scan(source).first { $0.kind == .comment && !$0.isUnterminated }
            .map { $0.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ").trimmingCharacters(in: .whitespaces) }
    }

    private static func selectorHelp(_ selector: String, receiver rc: STCompletionReceiver, scope: STEditorScope, definedHere: Bool) -> STQuickHelp {
        var h = STQuickHelp()
        h.title = selector
        h.subtitle = definedHere ? "method defined here" + (scope.className.map { " (\($0)\(scope.isClassSide ? " class" : ""))" } ?? "")
            : rc.isKnown ? "message to " + rc.summary : "selector"
        // The class whose methods are searched: the receiver's, or the edited class for a definition.
        var known = rc.isKnown ? rc.classRef : nil
        var classSide = rc.isClassSide
        if definedHere { known = (scope.superclassName ?? scope.className).flatMap { STCompletionEngine.classRef(named: $0) }; classSide = scope.isClassSide }
        let chain: [Runtime.ClassRef] = known.map { Runtime.superclassChain($0) } ?? []

        // 1. s-talk primitive.
        let kinds = STIntrospection.primitiveKinds(for: selector)
        if !kinds.isEmpty, !rc.isKnown || definedHere || rc.primitives.contains(selector) {
            h.add("s-talk primitive for: " + kinds.joined(separator: ", ") + ".")
        }

        // 2. Smalltalk-defined methods.
        var stMethods: [(STClassInfo, STMethod)] = []
        for info in STClassRegistry.shared.allInfos {
            for side in [false, true] { if let m = info.method(selector, classSide: side) { stMethods.append((info, m)) } }
        }
        if !chain.isEmpty {
            let names = Set(chain.map { Runtime.name($0) })
            let inChain = stMethods.filter { names.contains($0.0.name) && $0.1.isClassSide == classSide }
            if !inChain.isEmpty || rc.isKnown { stMethods = inChain }
        }
        for (info, m) in stMethods.prefix(6) {
            let place = m.file.map { "\(($0 as NSString).lastPathComponent):\(m.line)" } ?? "defined in a workspace"
            h.add("\(info.name)\(m.isClassSide ? " class" : "") >> \(selector)  —  \(place)", .smalltalk)
            if let c = firstComment(m.sourceText), !c.isEmpty { h.add("\"" + c + "\"", .comment) }
            if h.sourceFile == nil, let f = m.file { h.sourceFile = f; h.sourceRange = m.utf16Range }
            if h.browseClass == nil { h.browseClass = info.name; h.browseSelector = selector; h.browseClassSide = m.isClassSide }
        }
        if stMethods.count > 6 { h.add("… and \(stMethods.count - 6) more Smalltalk methods") }

        // 3. Objective-C methods.
        var objc = 0
        if let k = known {
            if let m = STCompletionEngine.methods(of: k, classSide: classSide).first(where: { $0.selector == selector }),
               STClassRegistry.shared.info(address: STCompletionEngine.classOf(m.declaredBy))?.method(selector, classSide: classSide) == nil {
                h.add(TypeDecoder.methodSignature(selector: selector, types: m.types, classMethod: classSide), .code)
                h.add((classSide ? "Class method" : "Instance method") + " declared by " + STCompletionEngine.publicName(m.declaredBy) + (definedHere ? " (this definition overrides it)." : "."))
                h.browseClass = h.browseClass ?? STCompletionEngine.publicName(m.declaredBy)
                h.browseSelector = selector
                h.browseClassSide = classSide
                objc = 1
            }
        } else {
            let index = CompletionIndex.shared
            index.ensureLoaded()
            if !index.isLoaded { h.add("(The Objective-C runtime is still being indexed; ask again in a moment.)") }
            // Group the implementing classes by signature.
            var groups: [(signature: String, classes: [String])] = []
            for imp in index.implementors(of: selector) {
                let target = imp.isClassMethod ? Runtime.metaclass(imp.cls) : imp.cls
                guard let t = target, let m = Runtime.methods(t).first(where: { $0.selector == selector }) else { continue }
                let sig = TypeDecoder.methodSignature(selector: selector, types: m.types, classMethod: imp.isClassMethod)
                if let g = groups.firstIndex(where: { $0.signature == sig }) { groups[g].classes.append(Runtime.name(imp.cls)) }
                else { groups.append((sig, [Runtime.name(imp.cls)])) }
                objc += 1
                if objc >= 400 { break }
            }
            groups.sort { $0.classes.count > $1.classes.count }
            for g in groups.prefix(4) {
                let classes = g.classes.sorted { ($0.count, $0) < ($1.count, $1) }
                h.add(g.signature, .code)
                h.add("Declared by " + classes.prefix(6).joined(separator: ", ") + (classes.count > 6 ? " and \(classes.count - 6) more" : "") + ".")
                if h.browseClass == nil, let c = classes.first {
                    h.browseClass = c; h.browseSelector = selector; h.browseClassSide = g.signature.hasPrefix("+")
                }
            }
            if groups.count > 4 { h.add("… and \(groups.count - 4) other signatures") }
        }
        if objc > 0 { h.appleSearchTerm = selector }
        if h.lines.isEmpty {
            h.add(rc.isKnown ? "\(rc.summary) has no method or primitive with this name that s-talk can see (it may still be forwarded)."
                             : "No primitive, Smalltalk method or public Objective-C method with this name is known.")
        }
        return h
    }
}

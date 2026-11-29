import Foundation

/// Result of parsing a whole source unit.
struct ParsedUnit {
    var temps: [String]
    var statements: [Node]
    var comments: [Comment]
}

final class Parser {
    let source: SourceFile
    private var toks: [Token]
    private var p = 0
    private var nesting = 0
    static let maxNesting = 400
    let comments: [Comment]

    init(_ source: SourceFile) throws {
        self.source = source
        let lx = Lexer(source)
        toks = try lx.tokenize()
        comments = lx.comments
    }

    private var cur: Token { toks[p] }
    private var prevEnd: Int { p > 0 ? toks[p - 1].end : 0 }
    private func peekTok(_ k: Int = 1) -> Token { toks[min(p + k, toks.count - 1)] }
    @discardableResult private func advance() -> Token { let t = toks[p]; if p < toks.count - 1 { p += 1 }; return t }

    private func err(_ msg: String, at t: Token? = nil) -> STSyntaxError {
        let tk = t ?? cur
        let (l, c) = source.lineColumn(tk.start)
        let found = tk.kind == .eof ? "end of input" : "'\(tk.text)'"
        return syntaxError("\(msg), found \(found)", line: l, column: c, incomplete: tk.kind == .eof, file: source.path)
    }

    private func expect(_ k: TokenKind, _ what: String) throws -> Token {
        guard cur.kind == k else { throw err("expected \(what)") }
        return advance()
    }

    // MARK: units and sequences

    /// A unit: optional temporaries, then statements and class definitions (DESIGN 2.2) in any order.
    func parseUnit() throws -> ParsedUnit {
        let temps = try parseTemps()
        var stmts: [Node] = []
        while true {
            while cur.kind == .period { advance() }
            if cur.kind == .eof { break }
            if let def = try parseClassDefinitionIfPresent() { stmts.append(def); continue }
            stmts.append(try parseStatement())
            if cur.kind == .period { continue }
            if cur.kind == .eof { break }
            throw err("expected '.' between statements")
        }
        return ParsedUnit(temps: temps, statements: stmts, comments: comments)
    }

    private func parseTemps() throws -> [String] {
        guard cur.kind == .bar else { return [] }
        advance()
        var names: [String] = []
        while cur.kind == .identifier { names.append(advance().text) }
        _ = try expect(.bar, "'|' to close temporaries")
        return names
    }

    private func parseStatements(until term: TokenKind) throws -> [Node] {
        var out: [Node] = []
        while true {
            while cur.kind == .period { advance() }
            if cur.kind == term || cur.kind == .eof { break }
            out.append(try parseStatement())
            if cur.kind == .period { continue }
            if cur.kind == term || cur.kind == .eof { break }
            throw err(term == .eof ? "expected '.' between statements" : "expected '.' or '\(closeText(term))'")
        }
        return out
    }

    private func closeText(_ k: TokenKind) -> String {
        switch k { case .rbracket: return "]"; case .rbrace: return "}"; case .rparen: return ")"; default: return "end" }
    }

    private func parseStatement() throws -> Node {
        if cur.kind == .caret {
            let t = advance()
            let e = try parseExpression()
            return ReturnNode(e, start: t.start, end: prevEnd)
        }
        let first = cur.start
        let e = try parseExpression()
        if first < e.start || prevEnd > e.end { e.statementExtent = (min(first, e.start), max(prevEnd, e.end)) }
        return e
    }

    static let reserved: Set<String> = ["self", "super", "nil", "true", "false", "thisContext"]

    private func parseExpression() throws -> Node {
        nesting += 1
        defer { nesting -= 1 }
        if nesting > Parser.maxNesting { throw err("expressions nested too deeply") }
        if cur.kind == .identifier && peekTok().kind == .assign {
            let t = advance()
            if Parser.reserved.contains(t.text) { throw err("cannot assign to '\(t.text)'", at: t) }
            advance()
            let v = try parseExpression()
            return AssignNode(VariableNode(t.text, start: t.start, end: t.end), v, start: t.start, end: prevEnd)
        }
        return try parseCascade()
    }

    private func parseCascade() throws -> Node {
        let e = try parseKeywordExpr()
        guard cur.kind == .semicolon else { return e }
        guard let first = e as? MessageNode else { throw err("cascade must follow a message send") }
        var parts = [CascadePart(site: first.site, args: first.args, selStart: first.selStart)]
        while cur.kind == .semicolon {
            advance()
            let selStart = cur.start
            switch cur.kind {
            case .identifier:
                parts.append(CascadePart(site: SendSite(advance().text), args: [], selStart: selStart))
            case .binary, .bar:
                let op = advance().text
                parts.append(CascadePart(site: SendSite(op), args: [try parseUnaryExpr()], selStart: selStart))
            case .keyword:
                var sel = "", args: [Node] = []
                while cur.kind == .keyword { sel += advance().text; args.append(try parseBinaryExpr()) }
                parts.append(CascadePart(site: SendSite(sel), args: args, selStart: selStart))
            default:
                throw err("expected message after ';'")
            }
        }
        return CascadeNode(receiver: first.receiver, parts: parts, start: e.start, end: prevEnd)
    }

    private func parseKeywordExpr() throws -> Node {
        let recv = try parseBinaryExpr()
        guard cur.kind == .keyword else { return recv }
        let selStart = cur.start
        var sel = "", args: [Node] = []
        while cur.kind == .keyword {
            sel += advance().text
            args.append(try parseBinaryExpr())
        }
        return MessageNode(receiver: recv, selector: sel, args: args, selStart: selStart, start: recv.start, end: prevEnd)
    }

    private func parseBinaryExpr() throws -> Node {
        var left = try parseUnaryExpr()
        while cur.kind == .binary || cur.kind == .bar {
            let opTok = advance()
            let right = try parseUnaryExpr()
            left = MessageNode(receiver: left, selector: opTok.text, args: [right], selStart: opTok.start, start: left.start, end: prevEnd)
        }
        return left
    }

    private func parseUnaryExpr() throws -> Node {
        var e = try parsePrimary()
        while cur.kind == .identifier {
            let t = advance()
            e = MessageNode(receiver: e, selector: t.text, args: [], selStart: t.start, start: e.start, end: t.end)
        }
        return e
    }

    private func isNegativeLiteral() -> Bool {
        cur.kind == .binary && cur.text == "-" && (peekTok().kind == .integer || peekTok().kind == .float) && peekTok().start == cur.end
    }

    private func negate(_ v: AnyObject?) -> AnyObject? {
        switch numValue(v) {
        case .int(let i): return makeInt(-i)
        case .dbl(let d): return makeDouble(-d)
        case nil: return v
        }
    }

    private func parsePrimary() throws -> Node {
        let t = cur
        switch t.kind {
        case .identifier:
            advance()
            return VariableNode(t.text, start: t.start, end: t.end)
        case .integer, .float, .string, .symbol, .character:
            advance()
            return LiteralNode(t.value, start: t.start, end: t.end)
        case .binary where isNegativeLiteral():
            advance()
            let n = advance()
            return LiteralNode(negate(n.value), start: t.start, end: n.end)
        case .literalArrayStart:
            advance()
            let a = try parseLiteralArrayBody()
            return LiteralNode(a, start: t.start, end: prevEnd)
        case .byteArrayStart:
            throw err("byte array literals #[...] are not supported")
        case .lbracket:
            return try parseBlock()
        case .lparen:
            advance()
            let e = try parseExpression()
            _ = try expect(.rparen, "')'")
            return e
        case .lbrace:
            advance()
            let elems = try parseStatements(until: .rbrace)
            _ = try expect(.rbrace, "'}'")
            return ArrayNode(elems, start: t.start, end: prevEnd)
        case .dictStart:
            advance()
            var pairs: [(Node, Node)] = []
            while true {
                while cur.kind == .period { advance() }
                if cur.kind == .rbrace || cur.kind == .eof { break }
                let at = cur
                let e = try parseExpression()
                guard let m = e as? MessageNode, m.site.selector == "->" else {
                    throw err("expected 'key -> value' in dictionary literal", at: at)
                }
                pairs.append((m.receiver, m.args[0]))
                if cur.kind == .period { continue }
                if cur.kind != .rbrace { throw err("expected '.' or '}' in dictionary literal") }
            }
            _ = try expect(.rbrace, "'}'")
            return DictNode(pairs, start: t.start, end: prevEnd)
        default:
            throw err("expected expression")
        }
    }

    private func parseLiteralArrayBody() throws -> NSArray {
        nesting += 1
        defer { nesting -= 1 }
        if nesting > Parser.maxNesting { throw err("literal arrays nested too deeply") }
        let out = NSMutableArray()
        while cur.kind != .rparen {
            let t = cur
            switch t.kind {
            case .eof: throw err("expected ')' to close literal array")
            case .integer, .float, .string, .symbol, .character:
                advance(); out.add(t.value!)
            case .binary where isNegativeLiteral():
                advance(); let n = advance(); out.add(negate(n.value)!)
            case .identifier:
                advance()
                switch t.text {
                case "true": out.add(stTrue)
                case "false": out.add(stFalse)
                case "nil": out.add(NSNull())
                default: out.add(STSymbol.intern(t.text))
                }
            case .keyword:
                var s = advance().text
                var last = t.end
                while cur.kind == .keyword && cur.start == last { last = cur.end; s += advance().text }
                out.add(STSymbol.intern(s))
            case .binary, .bar:
                advance(); out.add(STSymbol.intern(t.text))
            case .lparen, .literalArrayStart:
                advance(); out.add(try parseLiteralArrayBody())
            default:
                throw err("unexpected token in literal array")
            }
        }
        advance()
        return out.copy() as! NSArray
    }

    private func parseBlock() throws -> BlockNode {
        let open = advance()
        var params: [String] = []
        while cur.kind == .colon {
            advance()
            guard cur.kind == .identifier else { throw err("expected block parameter name after ':'") }
            params.append(advance().text)
        }
        if !params.isEmpty {
            if cur.kind == .bar { advance() }
            else if cur.kind != .rbracket { throw err("expected '|' after block parameters") }
        }
        let temps = try parseTemps()
        let body = try parseStatements(until: .rbracket)
        _ = try expect(.rbracket, "']'")
        return BlockNode(params: params, temps: temps, body: body, source: source, start: open.start, end: prevEnd)
    }
}

// MARK: - class definitions (DESIGN 2.2)

extension Parser {
    private func isBinary(_ t: Token, _ text: String) -> Bool { t.kind == .binary && t.text == text }

    /// Parses `Super subclass: Name [ ... ]`, `Name extend [ ... ]` or `Name class extend [ ... ]` if one starts here.
    func parseClassDefinitionIfPresent() throws -> ClassDefNode? {
        guard cur.kind == .identifier else { return nil }
        let t0 = cur, t1 = peekTok(1), t2 = peekTok(2), t3 = peekTok(3)
        if t1.kind == .keyword && t1.text == "subclass:" && t2.kind == .identifier && t3.kind == .lbracket {
            advance(); advance(); advance()
            return try parseClassBody(kind: .subclass(superclass: t0.text, superclassPos: t0.start), name: t2, start: t0.start)
        }
        if t1.kind == .identifier && t1.text == "extend" && t2.kind == .lbracket {
            advance(); advance()
            return try parseClassBody(kind: .extend, name: t0, start: t0.start)
        }
        if t1.kind == .identifier && t1.text == "class" && t2.kind == .identifier && t2.text == "extend" && t3.kind == .lbracket {
            advance(); advance(); advance()
            return try parseClassBody(kind: .classExtend, name: t0, start: t0.start)
        }
        return nil
    }

    private func parseClassBody(kind: ClassDefKind, name: Token, start: Int) throws -> ClassDefNode {
        if Parser.reserved.contains(name.text) { throw err("'\(name.text)' cannot be a class name", at: name) }
        let open = try expect(.lbracket, "'['")
        // Class comment: a "..." comment right after the opening bracket (before any other token).
        let commentToken = comments.first { $0.start >= open.end && $0.start < cur.start }
        var comment = commentToken?.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var slotDecls: [(start: Int, end: Int)] = []
        var slots: [(name: String, pos: Int)] = []
        var protocols: [(name: String, pos: Int)] = []
        var classVars: [ClassVarDef] = []
        var methods: [MethodDef] = []
        while cur.kind != .rbracket {
            switch cur.kind {
            case .eof:
                throw err("expected ']' to close the definition of \(name.text)")
            case .period:
                advance()
            case .bar:
                let barStart = cur.start
                advance()
                while cur.kind == .identifier {
                    let t = advance()
                    if Parser.reserved.contains(t.text) { throw err("'\(t.text)' cannot be an instance variable name", at: t) }
                    slots.append((t.text, t.start))
                }
                let close = try expect(.bar, "'|' to close the instance variable declaration")
                slotDecls.append((barStart, close.end))
            case .binary where cur.text == "<" && peekTok().kind == .keyword:
                let (key, value, at) = try parsePragma()
                switch key {
                case "protocol:": protocols.append((value, at))
                case "comment:": comment = value
                case "category:": break
                default: throw err("unknown class pragma <\(key)> (expected <protocol: Name> or <comment: 'text'>)", at: toks[max(0, p - 1)])
                }
            case .identifier where peekTok().kind == .assign:
                let t = advance()
                if Parser.reserved.contains(t.text) { throw err("cannot assign to '\(t.text)'", at: t) }
                guard let f = t.text.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(f) else {
                    throw err("class variable names must start with an uppercase letter", at: t)
                }
                advance()
                let value = try parseExpression()
                classVars.append(ClassVarDef(name: t.text, initializer: value, start: t.start))
                if cur.kind != .period && cur.kind != .rbracket { throw err("expected '.' after the class variable declaration") }
            case .identifier where peekTok().kind == .identifier && peekTok().text == "class"
                && isBinary(peekTok(2), ">>"):
                let t = cur
                if t.text != name.text { throw err("expected '\(name.text) class >> selector [ ... ]'", at: t) }
                advance(); advance(); advance()
                methods.append(try parseMethod(classSide: true, start: t.start))
            default:
                if case .classExtend = kind { methods.append(try parseMethod(classSide: true, start: cur.start)) }
                else { methods.append(try parseMethod(classSide: false, start: cur.start)) }
            }
        }
        advance()
        let node = ClassDefNode(kind: kind, name: name.text, namePos: name.start, slots: slots, protocols: protocols, comment: comment,
                                classVars: classVars, methods: methods, source: source, start: start, end: prevEnd)
        node.bodyStart = open.end
        node.commentEnd = commentToken?.end
        node.slotDeclarations = slotDecls
        return node
    }

    /// `<key: value>` where value is an identifier, string or symbol. Returns the key, the value and its offset.
    private func parsePragma() throws -> (String, String, Int) {
        advance() // <
        let key = advance().text
        let v = cur
        let value: String
        switch v.kind {
        case .identifier, .string, .symbol: value = v.text; advance()
        default: throw err("expected a name or string in <\(key) ...>")
        }
        guard cur.kind == .binary && cur.text == ">" else { throw err("expected '>' to close <\(key) ...>") }
        advance()
        return (key, value, v.start)
    }

    private func parseMethod(classSide: Bool, start: Int) throws -> MethodDef {
        let selStart = cur.start
        var selector = ""
        var params: [String] = []
        func param() throws {
            guard cur.kind == .identifier else { throw err("expected an argument name") }
            let t = advance()
            if Parser.reserved.contains(t.text) { throw err("'\(t.text)' cannot be an argument name", at: t) }
            if params.contains(t.text) { throw err("duplicate argument name '\(t.text)'", at: t) }
            params.append(t.text)
        }
        switch cur.kind {
        case .identifier:
            selector = advance().text
        case .binary:
            selector = advance().text
            try param()
        case .keyword:
            while cur.kind == .keyword { selector += advance().text; try param() }
        default:
            throw err("expected a method (selector followed by '['), an instance variable declaration or a class variable")
        }
        guard cur.kind == .lbracket else { throw err("expected '[' to start the body of method #\(selector)") }
        advance()
        var types: String? = nil
        var typesPos = 0
        var temps: [String] = []
        var sawTemps = false
        while true {
            if cur.kind == .binary && cur.text == "<" && peekTok().kind == .keyword {
                let (key, value, at) = try parsePragma()
                switch key {
                case "types:": types = value; typesPos = at
                case "category:": break
                default: throw err("unknown method pragma <\(key)> (expected <types: '...'>)", at: toks[max(0, p - 1)])
                }
            } else if cur.kind == .bar && !sawTemps {
                temps = try parseTemps()
                sawTemps = true
            } else {
                break
            }
        }
        let body = try parseStatements(until: .rbracket)
        _ = try expect(.rbracket, "']' to close method #\(selector)")
        return MethodDef(selector: selector, params: params, temps: temps, body: body, types: types, typesPos: typesPos,
                         isClassSide: classSide, start: start, end: prevEnd, selectorStart: selStart)
    }
}

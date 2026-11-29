import Foundation

/// Source text plus offset -> line/column mapping. Offsets count Unicode scalars.
public final class SourceFile {
    public let name: String
    /// Full path when the source was read from a file (error messages and class reflection use it).
    public var path: String?
    let chars: [Unicode.Scalar]
    private var lineStarts: [Int] = [0]

    public init(name: String, text: String) {
        self.name = name
        chars = Array(text.unicodeScalars)
        for (i, c) in chars.enumerated() where c == "\n" { lineStarts.append(i + 1) }
    }

    /// 1-based line and column.
    public func lineColumn(_ offset: Int) -> (line: Int, column: Int) {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return (lo + 1, offset - lineStarts[lo] + 1)
    }

    /// Number of Unicode scalars.
    public var count: Int { chars.count }

    /// UTF-16 offset (NSString / NSRange units) of a scalar offset.
    public func utf16Offset(_ scalarOffset: Int) -> Int {
        var n = 0
        for k in 0..<max(0, min(scalarOffset, chars.count)) { n += chars[k].value > 0xFFFF ? 2 : 1 }
        return n
    }

    /// Scalar offset of a 1-based line and column.
    public func offset(line: Int, column: Int) -> Int {
        guard line >= 1, line <= lineStarts.count else { return chars.count }
        return min(chars.count, lineStarts[line - 1] + max(0, column - 1))
    }

    public func text(_ start: Int, _ end: Int) -> String {
        let s = max(0, min(start, chars.count)), e = max(s, min(end, chars.count))
        var str = String.UnicodeScalarView()
        str.append(contentsOf: chars[s..<e])
        return String(str)
    }
}

enum TokenKind: Equatable {
    case identifier, keyword, binary, integer, float, string, symbol, character
    case literalArrayStart, dictStart, byteArrayStart
    case assign, caret, lbracket, rbracket, lparen, rparen, lbrace, rbrace
    case period, semicolon, colon, bar, eof
}

struct Token {
    var kind: TokenKind
    var text: String
    var value: AnyObject?
    var start: Int
    var end: Int
}

struct Comment {
    let start: Int
    let end: Int
    let text: String
}

final class Lexer {
    let source: SourceFile
    private let c: [Unicode.Scalar]
    private var i = 0
    private(set) var comments: [Comment] = []

    init(_ source: SourceFile) { self.source = source; c = source.chars }

    private func err(_ msg: String, at: Int, incomplete: Bool = false) -> STSyntaxError {
        let (l, col) = source.lineColumn(at)
        return syntaxError(msg, line: l, column: col, incomplete: incomplete, file: source.path)
    }

    @inline(__always) private func peek(_ k: Int = 0) -> Unicode.Scalar? { i + k < c.count ? c[i + k] : nil }

    static func isLetter(_ s: Unicode.Scalar) -> Bool { CharacterSet.letters.contains(s) || s == "_" }
    static func isDigit(_ s: Unicode.Scalar) -> Bool { s.value >= 48 && s.value <= 57 }
    static func isBinaryChar(_ s: Unicode.Scalar) -> Bool { "+-*/\\<>=~@%&?,!".unicodeScalars.contains(s) }

    func tokenize() throws -> [Token] {
        var out: [Token] = []
        while true {
            let t = try next()
            out.append(t)
            if t.kind == .eof { return out }
        }
    }

    private func skipSpaceAndComments() throws {
        while let ch = peek() {
            if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" || ch == "\u{0C}" { i += 1; continue }
            if ch == "\"" {
                let start = i
                i += 1
                while let d = peek(), d != "\"" { i += 1 }
                if peek() == nil { throw err("unterminated comment", at: start, incomplete: true) }
                i += 1
                comments.append(Comment(start: start, end: i, text: source.text(start + 1, i - 1)))
                continue
            }
            break
        }
    }

    private func next() throws -> Token {
        try skipSpaceAndComments()
        let start = i
        guard let ch = peek() else { return Token(kind: .eof, text: "", value: nil, start: i, end: i) }
        func tok(_ k: TokenKind, _ len: Int) -> Token {
            i += len
            return Token(kind: k, text: source.text(start, i), value: nil, start: start, end: i)
        }
        if Lexer.isLetter(ch) {
            while let d = peek(), Lexer.isLetter(d) || Lexer.isDigit(d) { i += 1 }
            if peek() == ":" && peek(1) != "=" {
                i += 1
                return Token(kind: .keyword, text: source.text(start, i), value: nil, start: start, end: i)
            }
            return Token(kind: .identifier, text: source.text(start, i), value: nil, start: start, end: i)
        }
        if Lexer.isDigit(ch) { return try number(start) }
        switch ch {
        case "'":
            let s = try stringBody()
            return Token(kind: .string, text: s, value: NSString(string: s), start: start, end: i)
        case "$":
            guard let d = peek(1) else { throw err("character literal expected after $", at: start, incomplete: true) }
            i += 2
            return Token(kind: .character, text: String(d), value: NSString(string: String(d)), start: start, end: i)
        case "#":
            guard let d = peek(1) else { throw err("unexpected end after #", at: start, incomplete: true) }
            if d == "(" { return tok(.literalArrayStart, 2) }
            if d == "{" { return tok(.dictStart, 2) }
            if d == "[" { return tok(.byteArrayStart, 2) }
            if d == "'" {
                i += 1
                let s = try stringBody()
                return Token(kind: .symbol, text: s, value: STSymbol.intern(s), start: start, end: i)
            }
            if Lexer.isLetter(d) {
                i += 1
                let s0 = i
                while let e = peek(), Lexer.isLetter(e) || Lexer.isDigit(e) || e == ":" { i += 1 }
                let s = source.text(s0, i)
                return Token(kind: .symbol, text: s, value: STSymbol.intern(s), start: start, end: i)
            }
            if Lexer.isBinaryChar(d) || d == "|" {
                i += 1
                let s0 = i
                while let e = peek(), Lexer.isBinaryChar(e) || e == "|" { i += 1 }
                let s = source.text(s0, i)
                return Token(kind: .symbol, text: s, value: STSymbol.intern(s), start: start, end: i)
            }
            throw err("unexpected character after #", at: start)
        case ":":
            if peek(1) == "=" { return tok(.assign, 2) }
            return tok(.colon, 1)
        case "^": return tok(.caret, 1)
        case "[": return tok(.lbracket, 1)
        case "]": return tok(.rbracket, 1)
        case "(": return tok(.lparen, 1)
        case ")": return tok(.rparen, 1)
        case "{": return tok(.lbrace, 1)
        case "}": return tok(.rbrace, 1)
        case ".": return tok(.period, 1)
        case ";": return tok(.semicolon, 1)
        case "|": return tok(.bar, 1)
        default:
            if Lexer.isBinaryChar(ch) {
                i += 1
                // `-` directly after another operator char starts a negative literal, not part of the operator.
                while let d = peek(), Lexer.isBinaryChar(d), !(d == "-" && peek(1).map(Lexer.isDigit) == true) { i += 1 }
                return Token(kind: .binary, text: source.text(start, i), value: nil, start: start, end: i)
            }
            throw err("unexpected character '\(ch)'", at: start)
        }
    }

    private func stringBody() throws -> String {
        let start = i
        i += 1
        var s = String.UnicodeScalarView()
        while true {
            guard let d = peek() else { throw err("unterminated string", at: start, incomplete: true) }
            i += 1
            if d == "'" {
                if peek() == "'" { s.append("'"); i += 1; continue }
                break
            }
            s.append(d)
        }
        return String(s)
    }

    private func digitValue(_ s: Unicode.Scalar) -> Int? {
        let v = s.value
        if v >= 48 && v <= 57 { return Int(v - 48) }
        if v >= 65 && v <= 90 { return Int(v - 55) }
        if v >= 97 && v <= 122 { return Int(v - 87) }
        return nil
    }

    private func number(_ start: Int) throws -> Token {
        while let d = peek(), Lexer.isDigit(d) { i += 1 }
        var text = source.text(start, i)
        if peek() == "r", let radix = Int(text), radix >= 2, radix <= 36 {
            i += 1
            let s0 = i
            var neg = false
            if peek() == "-" { neg = true; i += 1 }
            var value: Int64 = 0
            var overflow = false
            var dbl = 0.0
            while let d = peek(), let v = digitValue(d), v < radix {
                let (m, o1) = value.multipliedReportingOverflow(by: Int64(radix))
                let (a, o2) = m.addingReportingOverflow(Int64(v))
                if o1 || o2 { overflow = true }
                value = a
                dbl = dbl * Double(radix) + Double(v)
                i += 1
            }
            if i == s0 + (neg ? 1 : 0) { throw err("digits expected after radix", at: s0) }
            let obj: AnyObject = overflow ? makeDouble(neg ? -dbl : dbl) : makeInt(neg ? -value : value)
            return Token(kind: .integer, text: source.text(start, i), value: obj, start: start, end: i)
        }
        var isFloat = false
        if peek() == ".", let d = peek(1), Lexer.isDigit(d) {
            isFloat = true
            i += 1
            while let d = peek(), Lexer.isDigit(d) { i += 1 }
        }
        if peek() == "e", let d = peek(1), Lexer.isDigit(d) || (d == "-" && peek(2).map(Lexer.isDigit) == true) {
            isFloat = true
            i += 2
            while let d = peek(), Lexer.isDigit(d) { i += 1 }
        }
        text = source.text(start, i)
        if isFloat {
            guard let d = Double(text) else { throw err("bad number \(text)", at: start) }
            return Token(kind: .float, text: text, value: makeDouble(d), start: start, end: i)
        }
        if let v = Int64(text) { return Token(kind: .integer, text: text, value: makeInt(v), start: start, end: i) }
        return Token(kind: .integer, text: text, value: makeDouble(Double(text) ?? .infinity), start: start, end: i)
    }
}

// MARK: - syntax highlighting

/// Token classes for editors (STalkKit's highlighter). Ranges are UTF-16 (NSRange units).
public enum STHighlightKind: CaseIterable {
    case comment, string, symbol, number, character, keyword, pseudoVariable, assignment, returnCaret
    /// Class syntax (DESIGN 2.2): the class name of a definition, method selector patterns, pragmas.
    case classDefinition, methodSelector, pragma
}

public struct STHighlightSpan {
    public let kind: STHighlightKind
    public let location: Int
    public let length: Int
}

public enum STHighlighter {
    static let pseudo: Set<String> = ["self", "super", "nil", "true", "false", "thisContext"]

    /// Classifies the text with the s-talk lexer. Never throws: unterminated strings/comments extend to the end,
    /// unknown characters are skipped.
    public static func spans(_ text: String) -> [STHighlightSpan] {
        let src = SourceFile(name: "highlight", text: text)
        // Scalar offset -> UTF-16 offset table.
        var u16 = [Int](repeating: 0, count: src.chars.count + 1)
        for (k, ch) in src.chars.enumerated() { u16[k + 1] = u16[k] + (ch.value > 0xFFFF ? 2 : 1) }
        var out: [STHighlightSpan] = []
        func add(_ k: STHighlightKind, _ s: Int, _ e: Int) {
            guard e > s else { return }
            out.append(STHighlightSpan(kind: k, location: u16[s], length: u16[e] - u16[s]))
        }
        let lx = Lexer(src)
        var toks: [Token] = []
        var emittedComments = 0
        func flushComments() {
            while emittedComments < lx.comments.count {
                let c = lx.comments[emittedComments]
                add(.comment, c.start, c.end)
                emittedComments += 1
            }
        }
        while true {
            let before = lx.position
            do {
                let t = try lx.nextToken()
                flushComments()
                if t.kind != .eof { toks.append(t) }
                switch t.kind {
                case .eof: return out + classSyntaxSpans(toks, add: { k, s, e in STHighlightSpan(kind: k, location: u16[s], length: u16[e] - u16[s]) })
                case .string: add(.string, t.start, t.end)
                case .symbol: add(.symbol, t.start, t.end)
                case .integer, .float: add(.number, t.start, t.end)
                case .character: add(.character, t.start, t.end)
                case .keyword: add(.keyword, t.start, t.end)
                case .identifier: if pseudo.contains(t.text) { add(.pseudoVariable, t.start, t.end) }
                case .assign: add(.assignment, t.start, t.end)
                case .caret: add(.returnCaret, t.start, t.end)
                case .literalArrayStart, .dictStart, .byteArrayStart: add(.symbol, t.start, t.start + 1)
                default: break
                }
            } catch {
                flushComments()
                // Find what failed after skipping whitespace / complete comments.
                var p = before
                let n = src.chars.count
                while p < n {
                    if " \t\r\n\u{0C}".unicodeScalars.contains(src.chars[p]) { p += 1; continue }
                    if src.chars[p] == "\"", let close = src.chars[(p + 1)...].firstIndex(of: "\"") { p = close + 1; continue }
                    break
                }
                let structural = classSyntaxSpans(toks, add: { k, s, e in STHighlightSpan(kind: k, location: u16[s], length: u16[e] - u16[s]) })
                guard p < n else { return out + structural }
                let ch = src.chars[p]
                if ch == "\"" { add(.comment, p, src.chars.count); return out + structural }
                if ch == "'" || (ch == "#" && p + 1 < src.chars.count && src.chars[p + 1] == "'") {
                    add(ch == "#" ? .symbol : .string, p, src.chars.count); return out + structural
                }
                lx.position = p + 1
            }
        }
    }
}

extension STHighlighter {
    /// Spans for class definitions, method selector patterns and pragmas, found by bracket structure
    /// (works on incomplete text). They are meant to be applied after the token spans.
    static func classSyntaxSpans(_ t: [Token], add: (STHighlightKind, Int, Int) -> STHighlightSpan) -> [STHighlightSpan] {
        var out: [STHighlightSpan] = []
        let n = t.count
        func kind(_ i: Int) -> TokenKind? { i < n ? t[i].kind : nil }
        func text(_ i: Int) -> String { i < n ? t[i].text : "" }
        func isBin(_ i: Int, _ s: String) -> Bool { kind(i) == .binary && text(i) == s }
        /// A pragma `<key: value>` starting at i; returns the index after it.
        func pragma(_ i: Int) -> Int? {
            guard isBin(i, "<"), kind(i + 1) == .keyword else { return nil }
            var j = i + 2
            while j < n && !isBin(j, ">") && kind(j) != .rbracket && j < i + 6 { j += 1 }
            guard isBin(j, ">") else { return nil }
            out.append(add(.pragma, t[i].start, t[j].end))
            return j + 1
        }
        var depth = 0
        var bodies: [Int] = []       // depths of open class bodies
        var i = 0
        while i < n {
            let atBody = bodies.last == depth
            if depth == 0 && kind(i) == .identifier {
                var nameIdx: Int? = nil, open: Int? = nil
                if kind(i + 1) == .keyword && text(i + 1) == "subclass:" && kind(i + 2) == .identifier && kind(i + 3) == .lbracket { nameIdx = i + 2; open = i + 3 }
                else if kind(i + 1) == .identifier && text(i + 1) == "extend" && kind(i + 2) == .lbracket { nameIdx = i; open = i + 2 }
                else if text(i + 1) == "class" && text(i + 2) == "extend" && kind(i + 3) == .lbracket { nameIdx = i; open = i + 3 }
                if let ni = nameIdx, let o = open {
                    out.append(add(.classDefinition, t[ni].start, t[ni].end))
                    depth += 1; bodies.append(depth); i = o + 1
                    continue
                }
            }
            if atBody {
                if let j = pragma(i) { i = j; continue }
                if kind(i) == .bar { i += 1; while kind(i) == .identifier { i += 1 }; if kind(i) == .bar { i += 1 }; continue }
                var j = i
                if kind(j) == .identifier && text(j + 1) == "class" && isBin(j + 2, ">>") { j += 3 }
                var parts: [Int] = []
                if kind(j) == .identifier && kind(j + 1) == .lbracket { parts = [j]; j += 1 }
                else if kind(j) == .binary && kind(j + 1) == .identifier && kind(j + 2) == .lbracket { parts = [j]; j += 2 }
                else if kind(j) == .keyword {
                    var k = j
                    while kind(k) == .keyword && kind(k + 1) == .identifier { parts.append(k); k += 2 }
                    if kind(k) == .lbracket { j = k } else { parts = [] }
                }
                if !parts.isEmpty {
                    for p in parts { out.append(add(.methodSelector, t[p].start, t[p].end)) }
                    // Method body: pragmas right after the opening bracket.
                    depth += 1
                    var k = j + 1
                    while true {
                        if let e = pragma(k) { k = e; continue }
                        if kind(k) == .bar { var b = k + 1; while kind(b) == .identifier { b += 1 }; if kind(b) == .bar { k = b + 1; continue } }
                        break
                    }
                    i = k
                    continue
                }
            }
            switch kind(i) {
            case .lbracket: depth += 1
            case .rbracket:
                if bodies.last == depth { bodies.removeLast() }
                depth = max(0, depth - 1)
            default: break
            }
            i += 1
        }
        return out
    }
}

extension Lexer {
    var position: Int {
        get { i }
        set { i = newValue }
    }
    func nextToken() throws -> Token { try next() }
}

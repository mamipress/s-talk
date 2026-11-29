import Foundation

/// Lexing that never fails, for editors: the same recovery rules as `STHighlighter.spans`
/// (unknown characters are skipped; an unterminated comment / string / quoted symbol runs to the end).
struct TolerantLex {
    var tokens: [Token] = []
    /// Complete comments in source order.
    var comments: [Comment] = []
    /// The unterminated comment, string or symbol that runs to the end of the text.
    var tail: (kind: STHighlightKind, start: Int)?

    static func run(_ src: SourceFile) -> TolerantLex {
        var out = TolerantLex()
        let lx = Lexer(src)
        let n = src.chars.count
        while true {
            let before = lx.position
            do {
                let t = try lx.nextToken()
                if t.kind == .eof { break }
                out.tokens.append(t)
            } catch {
                // Find what failed after skipping whitespace / complete comments.
                var p = before
                while p < n {
                    if " \t\r\n\u{0C}".unicodeScalars.contains(src.chars[p]) { p += 1; continue }
                    if src.chars[p] == "\"", let close = src.chars[(p + 1)...].firstIndex(of: "\"") { p = close + 1; continue }
                    break
                }
                guard p < n else { break }
                let ch = src.chars[p]
                if ch == "\"" { out.tail = (.comment, p); break }
                if ch == "'" || (ch == "#" && p + 1 < n && src.chars[p + 1] == "'") {
                    out.tail = (ch == "#" ? .symbol : .string, p); break
                }
                lx.position = p + 1
            }
        }
        out.comments = lx.comments
        return out
    }
}

/// Token kinds for editor tools (completion, quick help).
public enum STEditorTokenKind {
    case identifier, keyword, binary, number, string, symbol, character
    case literalArrayStart, dictStart, byteArrayStart
    case assign, caret, lbracket, rbracket, lparen, rparen, lbrace, rbrace
    case period, semicolon, colon, bar
    case comment
}

/// A token of the tolerant lexer. Ranges are UTF-16 (NSRange units).
public struct STEditorToken {
    public let kind: STEditorTokenKind
    /// Identifier / keyword / operator text, or the value of a string / symbol literal.
    public let text: String
    public let location: Int
    public let length: Int
    /// True for the comment / string / symbol that is not closed (it runs to the end of the text).
    public let isUnterminated: Bool
    public var end: Int { location + length }
    public var range: NSRange { NSRange(location: location, length: length) }
}

public enum STEditorTokens {
    /// Tokens and comments of a text in source order. Never fails.
    public static func scan(_ text: String) -> [STEditorToken] {
        let src = SourceFile(name: "editor", text: text)
        var u16 = [Int](repeating: 0, count: src.chars.count + 1)
        for (k, ch) in src.chars.enumerated() { u16[k + 1] = u16[k] + (ch.value > 0xFFFF ? 2 : 1) }
        let lex = TolerantLex.run(src)
        var out: [STEditorToken] = []
        out.reserveCapacity(lex.tokens.count + lex.comments.count + 1)
        var ci = 0
        func comment(_ c: Comment) -> STEditorToken {
            STEditorToken(kind: .comment, text: c.text, location: u16[c.start], length: u16[c.end] - u16[c.start], isUnterminated: false)
        }
        for t in lex.tokens {
            while ci < lex.comments.count, lex.comments[ci].start < t.start { out.append(comment(lex.comments[ci])); ci += 1 }
            out.append(STEditorToken(kind: kind(t.kind), text: t.text, location: u16[t.start], length: u16[t.end] - u16[t.start], isUnterminated: false))
        }
        while ci < lex.comments.count { out.append(comment(lex.comments[ci])); ci += 1 }
        if let tail = lex.tail {
            let k: STEditorTokenKind = tail.kind == .comment ? .comment : (tail.kind == .symbol ? .symbol : .string)
            out.append(STEditorToken(kind: k, text: "", location: u16[tail.start], length: u16[src.chars.count] - u16[tail.start], isUnterminated: true))
        }
        return out
    }

    static func kind(_ k: TokenKind) -> STEditorTokenKind {
        switch k {
        case .identifier: return .identifier
        case .keyword: return .keyword
        case .binary: return .binary
        case .integer, .float: return .number
        case .string: return .string
        case .symbol: return .symbol
        case .character: return .character
        case .literalArrayStart: return .literalArrayStart
        case .dictStart: return .dictStart
        case .byteArrayStart: return .byteArrayStart
        case .assign: return .assign
        case .caret: return .caret
        case .lbracket: return .lbracket
        case .rbracket: return .rbracket
        case .lparen: return .lparen
        case .rparen: return .rparen
        case .lbrace: return .lbrace
        case .rbrace: return .rbrace
        case .period: return .period
        case .semicolon: return .semicolon
        case .colon: return .colon
        case .bar: return .bar
        case .eof: return .period
        }
    }
}

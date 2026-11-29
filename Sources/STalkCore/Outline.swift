import Foundation

/// Structure of a class file for editors (no compilation, no side effects). Ranges are UTF-16 (NSRange units).
public struct STOutlineMethod {
    public let selector: String
    public let isClassSide: Bool
    /// The whole method, from the selector pattern to the closing bracket.
    public let range: NSRange
    public let selectorRange: NSRange
}

public struct STOutlineClass {
    public let name: String
    /// Superclass name for `subclass:` definitions; nil for `extend` blocks.
    public let superclassName: String?
    public let isClassExtension: Bool
    public let range: NSRange
    public let methods: [STOutlineMethod]
    public var isExtension: Bool { superclassName == nil }
    /// Instance variable names (all declarations).
    public var slotNames: [String] = []
    /// `| ... |` declarations, each from the opening to the closing bar inclusive.
    public var slotDeclarations: [NSRange] = []
    /// Offset just after the body's opening bracket.
    public var bodyStart = 0
    /// End of the class comment right after the opening bracket, if there is one.
    public var commentEnd: Int?
}

public enum STOutline {
    /// Classes and methods of a source text, or the syntax error that prevents parsing it.
    public static func parse(_ text: String, name: String = "outline") -> (classes: [STOutlineClass], error: STSyntaxError?) {
        let src = SourceFile(name: name, text: text)
        let unit: ParsedUnit
        do { unit = try Parser(src).parseUnit() } catch let e as STSyntaxError { return ([], e) } catch { return ([], nil) }
        func r(_ a: Int, _ b: Int) -> NSRange { let x = src.utf16Offset(a); return NSRange(location: x, length: src.utf16Offset(b) - x) }
        let classes: [STOutlineClass] = unit.statements.compactMap { n in
            guard let d = n as? ClassDefNode else { return nil }
            var sup: String? = nil
            var classExt = false
            switch d.kind {
            case .subclass(let s, _): sup = s
            case .extend: break
            case .classExtend: classExt = true
            }
            let methods = d.methods.map { m -> STOutlineMethod in
                // Selector range: from the pattern start to the opening bracket of the body.
                var selEnd = m.selectorStart
                let chars = src.chars
                while selEnd < m.end && chars[selEnd] != "[" { selEnd += 1 }
                while selEnd > m.selectorStart && (chars[selEnd - 1] == " " || chars[selEnd - 1] == "\t") { selEnd -= 1 }
                return STOutlineMethod(selector: m.selector, isClassSide: m.isClassSide, range: r(m.start, m.end), selectorRange: r(m.selectorStart, selEnd))
            }
            var c = STOutlineClass(name: d.name, superclassName: sup, isClassExtension: classExt, range: r(d.start, d.end), methods: methods)
            c.slotNames = d.slots.map { $0.name }
            c.slotDeclarations = d.slotDeclarations.map { r($0.start, $0.end) }
            c.bodyStart = src.utf16Offset(d.bodyStart)
            c.commentEnd = d.commentEnd.map { src.utf16Offset($0) }
            return c
        }
        return (classes, nil)
    }
}

extension STInterpreter {
    /// Instance variables and values of an instance of a Smalltalk-defined class (empty for other objects).
    public static func slotValues(of obj: AnyObject) -> [(name: String, value: AnyObject?)] {
        guard let s = STSlots.of(obj, create: true) else { return [] }
        return zip(s.layout.names, s.values).map { ($0, $1) }
    }
}

import Foundation

/// A method in a class body: `selector [ <types: '...'> | temps | statements ]`.
final class MethodDef {
    let selector: String
    let params: [String]
    let temps: [String]
    let body: [Node]
    /// `<types: '...'>` given in the method, and its source offset.
    let types: String?
    let typesPos: Int
    let isClassSide: Bool
    /// Offsets of the whole method (selector pattern to closing bracket) and of the selector pattern.
    let start: Int
    let end: Int
    let selectorStart: Int
    init(selector: String, params: [String], temps: [String], body: [Node], types: String?, typesPos: Int,
         isClassSide: Bool, start: Int, end: Int, selectorStart: Int) {
        self.selector = selector; self.params = params; self.temps = temps; self.body = body
        self.types = types; self.typesPos = typesPos; self.isClassSide = isClassSide
        self.start = start; self.end = end; self.selectorStart = selectorStart
    }
}

/// A class-scoped variable declared in a class body: `Shared := nil.`
struct ClassVarDef {
    let name: String
    let initializer: Node
    let start: Int
}

enum ClassDefKind {
    case subclass(superclass: String, superclassPos: Int)
    case extend
    case classExtend
}

/// `Super subclass: Name [ ... ]`, `Name extend [ ... ]` or `Name class extend [ ... ]` as a top-level statement.
/// Evaluating it defines (or redefines / extends) the class and answers the class.
final class ClassDefNode: Node {
    let kind: ClassDefKind
    let name: String
    let namePos: Int
    let slots: [(name: String, pos: Int)]
    let protocols: [(name: String, pos: Int)]
    let comment: String?
    let classVars: [ClassVarDef]
    let methods: [MethodDef]
    let source: SourceFile
    /// Editor information: offset just after the body's '[', the end of the class comment that follows it, and the
    /// `| ... |` declarations (start of the first '|', end of the last).
    var bodyStart = 0
    var commentEnd: Int?
    var slotDeclarations: [(start: Int, end: Int)] = []

    init(kind: ClassDefKind, name: String, namePos: Int, slots: [(name: String, pos: Int)], protocols: [(name: String, pos: Int)],
         comment: String?, classVars: [ClassVarDef], methods: [MethodDef], source: SourceFile, start: Int, end: Int) {
        self.kind = kind; self.name = name; self.namePos = namePos; self.slots = slots; self.protocols = protocols
        self.comment = comment; self.classVars = classVars; self.methods = methods; self.source = source
        super.init(start: start, end: end)
    }

    var isExtension: Bool { if case .subclass = kind { return false }; return true }

    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        ctx.pos = start
        return try I.defineClass(self)
    }
}

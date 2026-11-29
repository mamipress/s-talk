import Foundation

/// Variables of a paused frame and evaluation in its context (4.7).
extension STDebugFrame {
    /// Slots visible at the executing position, by lexical level (0 = this frame, 1 = its outer frame, ...).
    func visibleSlots() -> [[VarSlot]] {
        var levels: [[VarSlot]] = []
        var c: STContext? = context
        var pos = context.pos
        while let x = c {
            levels.append(x.code.variables.filter { $0.start <= pos && pos < $0.end })
            pos = x.code.start
            c = x.outer
        }
        return levels
    }

    private func context(atLevel n: Int) -> STContext {
        var c = context
        for _ in 0..<n { c = c.outer! }
        return c
    }

    private var slotStore: STSlots? { receiver.flatMap { STSlots.of($0, create: true) } }

    /// self, arguments, temporaries, variables of enclosing frames visible from here, instance variables.
    public var variables: [STDebugVariable] {
        var out = [STDebugVariable(name: "self", value: receiver, kind: .receiver)]
        var seen: Set<String> = ["self"]
        for (level, slots) in visibleSlots().enumerated() {
            let ctx = context(atLevel: level)
            // Within a level a later declaration (an inner inlined block) shadows an earlier one.
            var chosen: [VarSlot] = []
            var names = Set<String>()
            for v in slots.reversed() where !seen.contains(v.name) && !names.contains(v.name) {
                names.insert(v.name)
                chosen.insert(v, at: 0)
            }
            seen.formUnion(names)
            for v in chosen {
                let kind: STDebugVariable.Kind = level > 0 ? .outer : (v.isArg ? .argument : .temporary)
                out.append(STDebugVariable(name: v.name, value: v.index < ctx.temps.count ? ctx.temps[v.index] : nil, kind: kind))
            }
        }
        if let s = slotStore {
            for (n, v) in zip(s.layout.names, s.values) where !seen.contains(n) {
                out.append(STDebugVariable(name: n, value: v, kind: .instanceVariable))
            }
        }
        return out
    }

    private func checkValid() throws -> STInterpreter {
        guard isValid, let I = interpreter else {
            let e = STRuntimeError()
            e.messageText = "the frame \(name) is no longer paused"
            throw e
        }
        return I
    }

    /// Assigns a variable visible in this frame (argument, temporary, outer variable or instance variable).
    public func setVariable(_ name: String, _ value: AnyObject?) throws {
        let I = try checkValid()
        for (level, slots) in visibleSlots().enumerated() {
            if let v = slots.last(where: { $0.name == name }) {
                context(atLevel: level).temps[v.index] = value
                return
            }
        }
        if let s = slotStore, let i = s.layout.names.firstIndex(of: name), let r = receiver {
            try I.assignSlot(s, i, name, value, r)
            return
        }
        let e = STRuntimeError()
        e.messageText = "\(self.name) has no variable named '\(name)'"
        throw e
    }

    /// Evaluates statements as if written inside this frame: its variables, outer variables, `self` and instance
    /// variables are visible and assignable; other lowercase names are workspace variables. `^` is not allowed.
    /// Errors pause again (nested) when debugging on error. `compiled` receives the source of the expression
    /// (to map error positions).
    public func evaluate(_ text: String, sourceName: String = "Debugger", compiled: (SourceFile) -> Void = { _ in }) throws -> AnyObject? {
        let I = try checkValid()
        let src = SourceFile(name: sourceName, text: text)
        compiled(src)
        let unit = try Parser(src).parseUnit()
        var scope: MethodScope? = nil
        if let names = slotStore?.layout.names {
            let owner = context.home.method?.owner
            scope = MethodScope(slots: context.home.method?.isClassSide == true ? [] : names, classSide: context.home.method?.isClassSide ?? false,
                                className: owner?.name ?? "", classVariable: { owner?.classVars[$0] })
        } else if let m = context.home.method {
            let owner = m.owner
            scope = MethodScope(slots: [], classSide: m.isClassSide, className: owner.name, classVariable: { owner.classVars[$0] })
        }
        let code = try Compiler(I, src).compileInFrame(unit.statements, temps: unit.temps, chain: visibleSlots(), scope: scope)
        return try I.run(code, receiver: receiver, outer: context)
    }
}

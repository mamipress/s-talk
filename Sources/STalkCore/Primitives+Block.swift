import Foundation

extension Primitives {
    static func registerBlock(_ t: inout [String: Prim]) {
        func b(_ r: AnyObject?) -> STBlock { r as! STBlock }
        t["value"] = { I, r, _ in try I.callBlock(b(r), []) }
        t["value:"] = { I, r, a in try I.callBlock(b(r), a) }
        t["value:value:"] = { I, r, a in try I.callBlock(b(r), a) }
        t["value:value:value:"] = { I, r, a in try I.callBlock(b(r), a) }
        t["value:value:value:value:"] = { I, r, a in try I.callBlock(b(r), a) }
        t["valueWithArguments:"] = { I, r, a in
            guard let arr = a[0] as? NSArray else { throw I.typeError("valueWithArguments:", "an Array", a[0]) }
            return try I.callBlock(b(r), (0..<arrayCount(arr)).map { arrayAt(arr, $0) })
        }
        t["numArgs"] = { _, r, _ in makeInt(b(r).numArgs) }
        t["whileTrue:"] = { I, r, a in
            var lp = LoopPool(); defer { lp.end() }
            while try I.truth(try I.callBlock(b(r), []), "whileTrue:") { _ = try I.value(of: a[0], [], "whileTrue:"); try lp.tick(I) }
            return nil
        }
        t["whileFalse:"] = { I, r, a in
            var lp = LoopPool(); defer { lp.end() }
            while !(try I.truth(try I.callBlock(b(r), []), "whileFalse:")) { _ = try I.value(of: a[0], [], "whileFalse:"); try lp.tick(I) }
            return nil
        }
        t["whileTrue"] = { I, r, _ in
            var lp = LoopPool(); defer { lp.end() }
            while try I.truth(try I.callBlock(b(r), []), "whileTrue") { try lp.tick(I) }
            return nil
        }
        t["whileFalse"] = { I, r, _ in
            var lp = LoopPool(); defer { lp.end() }
            while !(try I.truth(try I.callBlock(b(r), []), "whileFalse")) { try lp.tick(I) }
            return nil
        }
        t["repeat"] = { I, r, _ in
            var lp = LoopPool(); defer { lp.end() }
            while true { _ = try I.callBlock(b(r), []); try lp.tick(I) }
        }
        t["on:do:"] = { I, r, a in try I.onDo(b(r), a[0], a[1]) }
        t["ensure:"] = { I, r, a in
            let result: AnyObject?
            do { result = try I.callBlock(b(r), []) } catch {
                try I.runCleanup(a[0], "ensure:", during: error)
                throw error
            }
            _ = try I.value(of: a[0], [], "ensure:")
            return result
        }
        t["ifCurtailed:"] = { I, r, a in
            do { return try I.callBlock(b(r), []) } catch {
                try I.runCleanup(a[0], "ifCurtailed:", during: error)
                throw error
            }
        }
        t["asBlock:"] = { I, r, a in
            let sig = try I.argString(a[0], "asBlock:")
            let tr = try I.bridge.trampoline(sig)
            let src = b(r)
            if src.numArgs > tr.args.count {
                throw I.makeError(STTypeMismatch.self, "block takes \(src.numArgs) arguments but signature '\(sig)' provides \(tr.args.count)")
            }
            let copy = STBlock(node: src.node, outer: src.outer, receiver: src.receiver, home: src.home, interpreter: I)
            copy.signature = sig
            return copy
        }
        t["signature"] = { _, r, _ in b(r).signature.map { $0 as NSString } }
    }

    static func registerObjCBlock(_ t: inout [String: Prim]) {
        t["value"] = { I, r, a in try I.bridge.callObjCBlock(r!, a) }
        t["value:"] = t["value"]
        t["value:value:"] = t["value"]
        t["value:value:value:"] = t["value"]
        t["value:value:value:value:"] = t["value"]
        t["valueWithArguments:"] = { I, r, a in
            guard let arr = a[0] as? NSArray else { throw I.typeError("valueWithArguments:", "an Array", a[0]) }
            return try I.bridge.callObjCBlock(r!, (0..<arrayCount(arr)).map { arrayAt(arr, $0) })
        }
    }

    static func registerError(_ t: inout [String: Prim]) {
        func e(_ r: AnyObject?) -> STError { r as! STError }
        t["signal"] = { I, r, _ in
            let x = e(r)
            x.debugPaused = false
            I.stamp(x)
            x.handlerToken = nil
            throw x
        }
        t["signal:"] = { I, r, a in
            let x = e(r)
            x.messageText = try I.argString(a[0], "signal:")
            x.debugPaused = false
            I.stamp(x)
            x.handlerToken = nil
            throw x
        }
        t["messageText"] = { _, r, _ in e(r).effectiveMessageText as NSString }
        t["messageText:"] = { I, r, a in e(r).messageText = a[0] == nil ? nil : try I.argString(a[0], "messageText:"); return r }
        t["return:"] = { I, r, a in
            guard let tok = e(r).handlerToken else { throw I.makeError(STRuntimeError.self, "return: sent to an exception outside of its handler") }
            throw Unwind.handlerReturn(a[0], tok)
        }
        t["return"] = { I, r, _ in
            guard let tok = e(r).handlerToken else { throw I.makeError(STRuntimeError.self, "return sent to an exception outside of its handler") }
            throw Unwind.handlerReturn(nil, tok)
        }
        t["retry"] = { I, r, _ in
            guard let tok = e(r).handlerToken else { throw I.makeError(STRuntimeError.self, "retry sent to an exception outside of its handler") }
            throw Unwind.retry(tok)
        }
        t["pass"] = { I, r, _ in
            let x = e(r)
            x.handlerToken = nil
            if I.debugAttached { I.debugErrorSignaled(x) }
            throw x
        }
        t["outer"] = t["pass"]
        t["backtrace"] = { _, r, _ in e(r).backtrace.joined(separator: "\n") as NSString }
        t["printString"] = { _, r, _ in e(r).fullDescription as NSString }
    }

    static func registerClass(_ t: inout [String: Prim]) {
        func errorClass(_ r: AnyObject?) -> AnyClass? {
            guard let o = r, object_isClass(o), isSubclass(asClass(o), of: STError.self) else { return nil }
            return asClass(o)
        }
        t["name"] = { _, r, _ in NSStringFromClass(asClass(r!)) as NSString }
        t["signal"] = { I, r, _ in
            guard let c = errorClass(r) else { throw I.dnu(r, "signal") }
            throw try I.makeError(cls: c, nil)
        }
        t["signal:"] = { I, r, a in
            guard let c = errorClass(r) else { throw I.dnu(r, "signal:") }
            throw try I.makeError(cls: c, try I.argString(a[0], "signal:"))
        }
        t[","] = { I, r, a in
            guard let c1 = errorClass(r), let c2 = errorClass(a[0]) else {
                throw I.makeError(STTypeMismatch.self, ", on classes builds an exception set and needs two exception classes")
            }
            let s = STExceptionSet()
            s.classes = [c1, c2]
            return s
        }
    }

    static func registerExceptionSet(_ t: inout [String: Prim]) {
        t[","] = { I, r, a in
            guard let o = a[0], object_isClass(o), isSubclass(asClass(o), of: STError.self) else { throw I.typeError(",", "an exception class", a[0]) }
            let c = asClass(o)
            let s = STExceptionSet()
            s.classes = (r as! STExceptionSet).classes + [c]
            return s
        }
    }
}

extension STInterpreter {
    /// An exception of any exception class (including classes defined in Smalltalk), stamped with the backtrace.
    func makeError(cls: AnyClass, _ msg: String?) throws -> STError {
        if let t = cls as? STError.Type, NSStringFromClass(cls) == NSStringFromClass(t) { return makeError(t, msg) }
        guard let e = try bridge.sendDirect(cls, "new", []) as? STError else {
            throw makeError(STTypeMismatch.self, "\(NSStringFromClass(cls)) is not an exception class")
        }
        e.messageText = msg
        e.debugPaused = false
        stamp(e)
        return e
    }

    func handles(_ spec: AnyObject?, _ e: STError) throws -> Bool {
        if let set = spec as? STExceptionSet { return set.classes.contains { e.isKind(of: $0) } }
        if let o = spec, object_isClass(o) { return e.isKind(of: asClass(o)) }
        throw makeError(STTypeMismatch.self, "on:do: expects an exception class (e.g. Error) but got \(printString(spec))")
    }

    func onDo(_ body: STBlock, _ spec: AnyObject?, _ handler: AnyObject?) throws -> AnyObject? {
        _ = try handles(spec, STError())
        let token = HandlerToken()
        while true {
            // The handler stack is kept only while a debugger is attached (see debugDelegateChanged).
            let mark = debugAttached ? handlerStack.count : -1
            if mark >= 0 { handlerStack.append(spec) }
            do {
                let v = try callBlock(body, [])
                if mark >= 0 { popHandlers(mark) }
                return v
            } catch let e as STError {
                if mark >= 0 { popHandlers(mark) }
                // Debugger commands and terminations pass through every handler.
                if e.debugUnwind != nil { throw e }
                guard try handles(spec, e) else { throw e }
                e.handlerToken = token
                do {
                    let wantsArg = (handler as? STBlock)?.numArgs != 0
                    return try value(of: handler, wantsArg ? [e] : [], "on:do:")
                } catch Unwind.handlerReturn(let v, let t) where t === token {
                    return v
                } catch Unwind.retry(let t) where t === token {
                    continue
                }
            } catch {
                if mark >= 0 { popHandlers(mark) }
                throw error
            }
        }
    }
}

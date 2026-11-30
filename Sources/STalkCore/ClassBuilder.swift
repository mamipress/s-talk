import Foundation
import STShim

/// Selectors a Smalltalk method may not define (memory management and the hooks s-talk installs itself).
let forbiddenSelectors: Set<String> = [
    "retain", "release", "autorelease", "dealloc", "retainCount", "allocWithZone:",
    "_tryRetain", "_isDeallocating", "allowsWeakReference", "retainWeakReference", ".cxx_destruct",
    "respondsToSelector:", "valueForUndefinedKey:", "setValue:forUndefinedKey:",
]

/// A method compiled and typed but not yet installed (definitions are checked completely before anything changes).
private struct PreparedMethod {
    let def: MethodDef
    let frameSize: Int
    let info: CodeInfo
    let types: String
}

extension STInterpreter {
    /// Evaluates a class definition / extension (DESIGN 2.2, 3.4). Answers the class.
    func defineClass(_ d: ClassDefNode) throws -> AnyObject {
        switch d.kind {
        case .subclass(let superName, let superPos): return try defineSubclass(d, superName, superPos)
        case .extend, .classExtend: return try extendClass(d)
        }
    }

    private func defError(_ d: ClassDefNode, _ at: Int, _ msg: String) -> STSyntaxError {
        let (l, c) = d.source.lineColumn(at)
        return syntaxError(msg, line: l, column: c, file: d.source.path)
    }

    private func resolveClass(_ name: String) -> AnyClass? {
        if let b = globals[name], let v = b.value, object_isClass(v) { return asClass(v) }
        return NSClassFromString(name)
    }

    // MARK: subclass:

    private func defineSubclass(_ d: ClassDefNode, _ superName: String, _ superPos: Int) throws -> AnyObject {
        guard let superclass = resolveClass(superName) else {
            throw defError(d, superPos, "superclass '\(superName)' of \(d.name) is not defined")
        }
        let reg = STClassRegistry.shared
        var existing: STClassInfo? = nil
        if let cls = NSClassFromString(d.name) {
            guard let i = reg.info(cls), i.isSmalltalkDefined else {
                throw defError(d, d.namePos, "\(d.name) already exists and was not defined in Smalltalk; use '\(d.name) extend [ ... ]' to add methods")
            }
            if let old = class_getSuperclass(cls), old !== superclass {
                throw defError(d, superPos, "the superclass of \(d.name) is \(NSStringFromClass(old)); changing it to \(superName) requires restarting s-talk")
            }
            existing = i
        }
        if d.name.contains(where: { !$0.isLetter && !$0.isNumber && $0 != "_" }) {
            throw defError(d, d.namePos, "invalid class name '\(d.name)'")
        }
        // Instance variables: inherited (Smalltalk superclasses) first.
        let inherited = reg.smalltalkInfo(forInstanceOf: superclass)?.layout.names ?? []
        var own: [String] = []
        for s in d.slots {
            if inherited.contains(s.name) { throw defError(d, s.pos, "instance variable '\(s.name)' is already defined in a superclass") }
            if own.contains(s.name) { throw defError(d, s.pos, "duplicate instance variable '\(s.name)'") }
            own.append(s.name)
        }
        let slotNames = inherited + own
        var protocols: [Protocol] = []
        for p in d.protocols {
            guard let proto = objc_getProtocol(p.name) else {
                throw defError(d, p.pos, "unknown protocol '\(p.name)' (is its framework loaded? try sys import: '...')")
            }
            protocols.append(proto)
        }
        let info = existing ?? STClassInfo(cls: superclass, name: d.name, smalltalk: true)
        // Class variables visible to methods: own (existing bindings are kept), then inherited.
        var newVars: [String: Binding] = [:]
        for cv in d.classVars {
            if newVars[cv.name] != nil { throw defError(d, cv.start, "duplicate class variable '\(cv.name)'") }
            newVars[cv.name] = info.classVars[cv.name] ?? Binding(name: cv.name, value: nil, defined: true)
        }
        let lookupVar: (String) -> Binding? = { n in newVars[n] ?? self.inheritedClassVariable(n, from: superclass) }
        let prepared = try prepareMethods(d, owner: info, slots: slotNames, lookupVar: lookupVar,
                                          typeSource: { m in
            try self.inferTypes(m, d, lookup: m.isClassSide ? object_getClass(superclass)! : superclass,
                                protocols: protocols, inheritedProtocolsFrom: superclass)
        })
        // Existing IMP signatures cannot change (the runtime keeps the first type encoding).
        if let e = existing {
            for p in prepared {
                let tr = p.def.isClassSide ? e.metaTrampolines[p.def.selector] : e.trampolines[p.def.selector]
                if let t = tr, !sameSignature(t.types, p.types) {
                    throw defError(d, p.def.selectorStart, "the type signature of #\(p.def.selector) changed from '\(t.types)' to '\(p.types)'; this requires restarting s-talk")
                }
            }
        }
        // Commit.
        if existing == nil {
            guard let cls = objc_allocateClassPair(superclass, d.name, 0) else {
                throw defError(d, d.namePos, "could not create class \(d.name)")
            }
            if reg.smalltalkInfo(forInstanceOf: superclass) == nil {
                st_install_class_hooks(Unmanaged.passUnretained(cls as AnyObject).toOpaque(), slotGetHook, slotSetHook, respondsHook)
            }
            for p in protocols { class_addProtocol(cls, p) }
            objc_registerClassPair(cls)
            info.cls = cls
        } else {
            for p in protocols where !class_conformsToProtocol(info.cls, p) { class_addProtocol(info.cls, p) }
        }
        info.interpreter = self
        info.protocols = d.protocols.map { $0.name }
        info.comment = d.comment
        info.sourcePath = d.source.path
        info.definition = d
        info.ownSlots = own
        let layoutChanged = info.layout.names != slotNames
        if layoutChanged { let l = STLayout(slotNames); info.layout.successor = l; info.layout = l }
        // Class variables: new ones are initialized, existing ones keep their values.
        let added = d.classVars.filter { info.classVars[$0.name] == nil }
        info.classVars = newVars
        info.classVarOrder = d.classVars.map { $0.name }
        try install(prepared, on: info, from: d, replacing: true)
        installSetters(info, own, superclass: superclass)
        if existing == nil { reg.register(info) } else { reg.changed() }
        bridge.invalidatePlans()
        if layoutChanged || existing != nil { try recompileSubclasses(of: info) }
        for cv in added {
            let scope = MethodScope(slots: [], classSide: true, className: d.name, classVariable: lookupVar)
            let code = try Compiler(self, d.source).compileInitializer(cv.initializer, scope: scope, name: "\(d.name) class variable \(cv.name)")
            newVars[cv.name]!.value = try activate(code, info.cls)
        }
        return info.cls
    }

    private func inheritedClassVariable(_ name: String, from cls: AnyClass) -> Binding? {
        var c: AnyClass? = cls
        while let k = c {
            if let i = STClassRegistry.shared.info(k), i.isSmalltalkDefined, let b = i.classVars[name] { return b }
            c = class_getSuperclass(k)
        }
        return nil
    }

    // MARK: extend

    private func extendClass(_ d: ClassDefNode) throws -> AnyObject {
        guard let cls = resolveClass(d.name) else { throw defError(d, d.namePos, "cannot extend '\(d.name)': no such class") }
        if let s = d.slots.first {
            throw defError(d, s.pos, "instance variables can only be declared in the class definition (\(d.name) subclass: ...)")
        }
        if let cv = d.classVars.first { throw defError(d, cv.start, "class variables can only be declared in the class definition") }
        if let p = d.protocols.first { throw defError(d, p.pos, "<protocol:> can only be used in a class definition") }
        let reg = STClassRegistry.shared
        let info = reg.info(cls) ?? STClassInfo(cls: cls, name: NSStringFromClass(cls), smalltalk: false)
        let stInfo = reg.smalltalkInfo(forInstanceOf: cls)
        let slots = stInfo?.layout.names ?? []
        let lookupVar: (String) -> Binding? = { n in self.inheritedClassVariable(n, from: cls) }
        let prepared = try prepareMethods(d, owner: info, slots: slots, lookupVar: lookupVar, typeSource: { m in
            let target: AnyClass = m.isClassSide ? object_getClass(cls)! : cls
            // An extension replacing an existing method keeps its signature; otherwise as for a subclass.
            let tr = m.isClassSide ? info.metaTrampolines[m.selector] : info.trampolines[m.selector]
            if let t = tr {
                if let explicit = m.types, !self.sameSignature(explicit, t.types) {
                    throw self.defError(d, m.typesPos, "the type signature of #\(m.selector) changed from '\(t.types)' to '\(explicit)'; this requires restarting s-talk")
                }
                return t.types
            }
            return try self.inferTypes(m, d, lookup: target, protocols: [], inheritedProtocolsFrom: cls)
        })
        info.interpreter = self
        try install(prepared, on: info, from: d, replacing: false)
        if reg.info(cls) == nil { reg.register(info) } else { reg.changed() }
        bridge.invalidatePlans()
        return cls
    }

    // MARK: methods

    private func prepareMethods(_ d: ClassDefNode, owner: STClassInfo, slots: [String], lookupVar: @escaping (String) -> Binding?,
                                typeSource: (MethodDef) throws -> String) throws -> [PreparedMethod] {
        var out: [PreparedMethod] = []
        var seen = Set<String>()
        for m in d.methods {
            let key = (m.isClassSide ? "+" : "-") + m.selector
            if seen.contains(key) { throw defError(d, m.selectorStart, "method #\(m.selector) is defined twice") }
            seen.insert(key)
            if forbiddenSelectors.contains(m.selector) {
                throw defError(d, m.selectorStart, "#\(m.selector) cannot be overridden in Smalltalk (memory management and KVC/respondsTo hooks are handled by s-talk)")
            }
            let scope = MethodScope(slots: m.isClassSide ? [] : slots, classSide: m.isClassSide, className: d.name, classVariable: lookupVar,
                                    hiddenSlots: m.isClassSide ? slots : [])
            let name = "\(d.name)\(m.isClassSide ? " class" : "")>>\(m.selector)"
            let (frameSize, info) = try Compiler(self, d.source).compileMethod(m, scope: scope, name: name)
            let types = try typeSource(m)
            out.append(PreparedMethod(def: m, frameSize: frameSize, info: info, types: types))
        }
        return out
    }

    /// Swaps the method tables and adds IMPs for new selectors.
    /// `replacing`: a class definition replaces all its non-extension methods; an extension only adds/replaces
    /// (methods it defined earlier from the same file and no longer defines are removed).
    private func install(_ prepared: [PreparedMethod], on info: STClassInfo, from d: ClassDefNode, replacing: Bool) throws {
        let isExt = d.isExtension
        var newInst: [String: STMethod] = [:], newClass: [String: STMethod] = [:]
        for p in prepared {
            let m = STMethod(def: p.def, owner: info, frameSize: p.frameSize, info: p.info, types: p.types, isExtension: isExt, source: d.source)
            m.loadStamp = loadStamp
            if p.def.isClassSide { newClass[m.selector] = m } else { newInst[m.selector] = m }
        }
        func keep(_ old: STMethod) -> Bool {
            if replacing { return old.isExtension }
            // Extension re-applied from the same file: drop what that file no longer defines.
            guard let path = d.source.path else { return true }
            // Methods from an earlier block of the same load (`X extend [...]` then `X class extend [...]`) stay.
            if loadStamp != 0 && old.loadStamp == loadStamp { return true }
            return !(old.isExtension && old.file == path)
        }
        var inst = info.instanceMethods.filter { keep($0.value) }
        var cls = info.classMethods.filter { keep($0.value) }
        for (k, v) in newInst { inst[k] = v }
        for (k, v) in newClass { cls[k] = v }
        let removedInst = Set(info.instanceMethods.keys).subtracting(inst.keys)
        let removedClass = Set(info.classMethods.keys).subtracting(cls.keys)
        info.instanceMethods = inst
        info.classMethods = cls
        for p in prepared { try installIMP(info, p.def.selector, p.def.isClassSide, p.types) }
        for s in removedInst { restoreOriginal(info, s, false) }
        for s in removedClass { restoreOriginal(info, s, true) }
    }

    /// Generates `setX:` for instance variables that have no such method (nib outlets use setters, not undefined keys).
    private func installSetters(_ info: STClassInfo, _ own: [String], superclass: AnyClass) {
        let raw = Unmanaged.passUnretained(info.cls as AnyObject).toOpaque()
        for slot in own {
            let name = setterName(slot)
            let sel = NSSelectorFromString(name)
            if info.instanceMethods[name] != nil || info.autoSetters.contains(name) || class_getInstanceMethod(superclass, sel) != nil { continue }
            st_add_slot_setter(raw, sel, slotSetterHook)
            info.autoSetters.insert(name)
        }
    }

    private func installIMP(_ info: STClassInfo, _ selector: String, _ classSide: Bool, _ types: String) throws {
        if (classSide ? info.metaTrampolines[selector] : info.trampolines[selector]) != nil { return }
        let target: AnyClass = classSide ? object_getClass(info.cls)! : info.cls
        let tr: MethodTrampoline
        do { tr = try MethodTrampoline(info: info, selector: selector, isMeta: classSide, types: types) } catch let e as TypeError {
            throw makeError(STTypeMismatch.self, "cannot install #\(selector) (\(types)): \(e.message)")
        }
        let sel = tr.sel
        if !classSide && info.autoSetters.contains(selector) {
            // A Smalltalk method replaces the generated setter.
            class_replaceMethod(target, sel, tr.imp, types)
        } else if !class_addMethod(target, sel, tr.imp, types) {
            // The class itself already implements it (extension of an existing method).
            if !info.isSmalltalkDefined, let f = currentFile, let pkg = packageOwning(file: f) {
                throw makeError(STRuntimeError.self, packageReplacementMessage(info.name, selector, classSide, pkg))
            }
            if let m = class_getInstanceMethod(target, sel) { tr.originalIMP = method_getImplementation(m) }
            warningHandler("\(classSide ? "+" : "-")[\(info.name) \(selector)] replaces an existing Objective-C method")
            class_replaceMethod(target, sel, tr.imp, types)
        }
        if classSide { info.metaTrampolines[selector] = tr } else { info.trampolines[selector] = tr }
    }

    /// After a file was filed in again: removes extension methods it installed earlier but no longer defines.
    func removeStaleExtensions(file: String) {
        var changed = false
        for info in STClassRegistry.shared.allInfos {
            for (side, table) in [(false, info.instanceMethods), (true, info.classMethods)] {
                for (sel, m) in table where m.isExtension && m.file == file && m.loadStamp != loadStamp {
                    if side { info.classMethods[sel] = nil } else { info.instanceMethods[sel] = nil }
                    restoreOriginal(info, sel, side)
                    changed = true
                }
            }
        }
        if changed { STClassRegistry.shared.changed(); bridge.invalidatePlans() }
    }

    /// A removed extension method that replaced an ObjC method gets the original implementation back.
    private func restoreOriginal(_ info: STClassInfo, _ selector: String, _ classSide: Bool) {
        if !classSide && info.autoSetters.contains(selector), let t = info.trampolines[selector] {
            // Removed Smalltalk method named like a slot setter: the generated setter comes back.
            st_add_slot_setter(Unmanaged.passUnretained(info.cls as AnyObject).toOpaque(), t.sel, slotSetterHook)
            info.trampolines[selector] = nil
            return
        }
        let tr = classSide ? info.metaTrampolines[selector] : info.trampolines[selector]
        guard let t = tr, let orig = t.originalIMP else { return }
        let target: AnyClass = classSide ? object_getClass(info.cls)! : info.cls
        class_replaceMethod(target, t.sel, orig, t.types)
        if classSide { info.metaTrampolines[selector] = nil } else { info.trampolines[selector] = nil }
    }

    /// Recompiles Smalltalk subclasses (their inherited instance variables or class variables may have changed).
    private func recompileSubclasses(of info: STClassInfo) throws {
        let reg = STClassRegistry.shared
        for sub in reg.smalltalkSubclasses(of: info.cls) {
            guard let sup = class_getSuperclass(sub.cls) else { continue }
            let names = (reg.smalltalkInfo(forInstanceOf: sup)?.layout.names ?? []) + sub.ownSlots
            if names != sub.layout.names { let l = STLayout(names); sub.layout.successor = l; sub.layout = l }
            let lookupVar: (String) -> Binding? = { n in sub.classVars[n] ?? self.inheritedClassVariable(n, from: sup) }
            for m in sub.methods {
                let scope = MethodScope(slots: m.isClassSide ? [] : names, classSide: m.isClassSide, className: sub.name, classVariable: lookupVar)
                let (fs, ci) = try Compiler(self, m.source).compileMethod(m.def, scope: scope, name: m.info.name)
                m.frameSize = fs
                m.info = ci
            }
        }
        reg.changed()
    }

    // MARK: type encodings (DESIGN 2.2 / 3.3)

    func sameSignature(_ a: String, _ b: String) -> Bool {
        func strip(_ s: String) -> String { String(s.filter { !$0.isNumber }) }
        return strip(a) == strip(b)
    }

    /// `<types:>` → superclass method → declared protocols → protocols adopted by superclasses → all `id`.
    private func inferTypes(_ m: MethodDef, _ d: ClassDefNode, lookup cls: AnyClass, protocols: [Protocol],
                            inheritedProtocolsFrom root: AnyClass) throws -> String {
        let arity = m.params.count
        let sel = NSSelectorFromString(m.selector)
        func check(_ types: String, _ origin: String, at: Int) throws -> String {
            let sig: [STType]
            do { sig = try TypeEncoding.parseSignature(types) } catch let e as TypeError {
                throw defError(d, at, "bad type encoding '\(types)' for #\(m.selector) (\(origin)): \(e.message)")
            }
            guard sig.count >= 3, case .object = sig[1], case .sel = sig[2] else {
                throw defError(d, at, "type encoding '\(types)' for #\(m.selector) (\(origin)) must start with <return type>@: (receiver and selector)")
            }
            if sig.count - 3 != arity {
                throw defError(d, at, "type encoding '\(types)' for #\(m.selector) (\(origin)) has \(sig.count - 3) argument(s) but the selector takes \(arity)")
            }
            for t in sig {
                if let r = TypeEncoding.unsupportedReason(t) {
                    throw defError(d, at, "type encoding '\(types)' for #\(m.selector) (\(origin)) uses an unsupported type (\(r))\(origin == "<types:>" ? "" : "; declare <types: '...'>")")
                }
                if case .pointer(.unsupported(let w)) = t, w == "function pointer" {
                    throw defError(d, at, "type encoding '\(types)' for #\(m.selector) (\(origin)) uses a function pointer, which is not supported")
                }
                if case .block = t {
                    throw defError(d, at, "type encoding '\(types)' for #\(m.selector) (\(origin)) takes or returns a block, which Smalltalk methods do not support yet")
                }
            }
            return types
        }
        if let t = m.types { return try check(t, "<types:>", at: m.typesPos) }
        if let meth = class_getInstanceMethod(cls, sel), let t = method_getTypeEncoding(meth) {
            return try check(String(cString: t), "inherited from \(NSStringFromClass(cls))", at: m.selectorStart)
        }
        func fromProtocol(_ p: Protocol) -> String? {
            for required in [true, false] {
                let desc = protocol_getMethodDescription(p, sel, required, !m.isClassSide)
                if let t = desc.types { return String(cString: t) }
            }
            return nil
        }
        for p in protocols {
            if let t = fromProtocol(p) { return try check(t, "protocol \(String(cString: protocol_getName(p)))", at: m.selectorStart) }
        }
        var c: AnyClass? = root
        while let k = c {
            var n: UInt32 = 0
            if let list = class_copyProtocolList(k, &n) {
                let ps = (0..<Int(n)).map { list[$0] }
                for p in ps {
                    if let t = fromProtocol(p) { return try check(t, "protocol \(String(cString: protocol_getName(p))) of \(NSStringFromClass(k))", at: m.selectorStart) }
                }
            }
            c = class_getSuperclass(k)
        }
        return "@@:" + String(repeating: "@", count: arity)
    }
}

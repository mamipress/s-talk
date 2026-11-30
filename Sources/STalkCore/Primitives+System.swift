import Foundation
import STShim

extension Primitives {
    static func registerSys(_ t: inout [String: Prim]) {
        t["log:"] = { I, _, a in
            FileHandle.standardError.write((I.displayString(a[0]) + "\n").data(using: .utf8)!)
            return a[0]
        }
        t["cFunction:"] = { I, _, a in try I.bridge.cFunction(try I.argString(a[0], "cFunction:"), types: nil) }
        t["cFunction:types:"] = { I, _, a in
            try I.bridge.cFunction(try I.argString(a[0], "cFunction:types:"), types: try I.argString(a[1], "cFunction:types:"))
        }
        t["import:"] = { I, _, a in
            let name = try I.argString(a[0], "import:")
            let path = name.contains("/") ? name : "/System/Library/Frameworks/\(name).framework/\(name)"
            if st_dlopen(path) == nil {
                let msg = st_dlerror().map { String(cString: $0) } ?? "unknown error"
                throw I.makeError(STRuntimeError.self, "could not load '\(name)': \(msg)")
            }
            return stTrue
        }
        t["halt"] = { I, r, _ in try I.debugHalt(nil); return r }
        t["halt:"] = { I, r, a in try I.debugHalt(try I.argString(a[0], "halt:")); return r }
        t["debugOnError"] = { I, _, _ in stBool(I.debugDelegate != nil && I.debugOnError) }
        t["debugOnError:"] = { I, _, a in
            let on = try I.argBool(a[0], "debugOnError:")
            I.debugOnError = on
            if on && I.debugDelegate == nil { I.debuggerRequested?() }
            return a[0]
        }
        t["evaluate:"] = { I, _, a in try I.evaluate(try I.argString(a[0], "evaluate:"), name: "evaluate:") }
        t["fileIn:"] = { I, _, a in try I.fileIn(try I.argString(a[0], "fileIn:")) }
        t["fileInDirectory:"] = { I, _, a in try I.fileInDirectory(try I.argString(a[0], "fileInDirectory:")) }
        t["packageDirectory:"] = { I, _, a in try I.packageDirectory(try I.argString(a[0], "packageDirectory:")) as NSString }
        // Sends through the Objective-C runtime only (calls the IMP of a Smalltalk method like ObjC code would).
        t["objcSend:to:withArguments:"] = { I, _, a in
            let sel = try I.argString(a[0], "objcSend:to:withArguments:")
            guard let o = a[1] else { throw I.makeError(STRuntimeError.self, "objcSend:to:withArguments: needs a receiver") }
            guard let arr = a[2] as? NSArray else { throw I.typeError("objcSend:to:withArguments:", "an Array", a[2]) }
            return try I.bridge.sendDirect(o, sel, (0..<arrayCount(arr)).map { arrayAt(arr, $0) })
        }
        t["currentFile"] = { I, _, _ in I.currentFile.map { $0 as NSString } }
        func tools(_ I: STInterpreter, _ what: String) throws -> STToolProvider {
            guard let t = I.tools else { throw I.makeError(STRuntimeError.self, "sys \(what) needs the s-talk GUI tools (STalkKit; e.g. the STalkApp IDE)") }
            return t
        }
        t["inspect:"] = { I, _, a in try tools(I, "inspect:").inspect(a[0]); return a[0] }
        t["browse:"] = { I, _, a in try tools(I, "browse:").browse(a[0]); return a[0] }
        t["showWorkspace"] = { I, r, _ in try tools(I, "showWorkspace").showWorkspace(); return r }
        t["loadNib:owner:"] = { I, _, a in
            let path = I.absolutePath(try I.argString(a[0], "loadNib:owner:"))
            return try tools(I, "loadNib:owner:").loadNib(path, owner: a[1], interpreter: I)
        }
        // Provided by the host (STalkUI / STalkBuilder register them in `hostPrimitives`).
        for sel in ["loadUI:owner:", "loadUI:", "editUI:"] {
            t[sel] = { I, _, a in
                guard let h = I.hostPrimitives[sel] else {
                    throw I.makeError(STRuntimeError.self, "sys \(sel) needs the s-talk UI support (STalkUI; e.g. the STalkApp IDE)")
                }
                return try h(I, a)
            }
        }
        t["residentMemory"] = { _, _, _ in makeInt(Int64(st_resident_size())) }
        t["physFootprint"] = { _, _, _ in makeInt(Int64(st_phys_footprint())) }
        t["fastPath"] = { I, _, _ in stBool(I.bridge.fastPathEnabled) }
        t["fastPath:"] = { I, _, a in I.bridge.fastPathEnabled = try I.argBool(a[0], "fastPath:"); return a[0] }
        t["fastPathCalls"] = { I, _, _ in makeInt(I.bridge.fastPathCalls) }
        t["generalPathCalls"] = { I, _, _ in makeInt(I.bridge.generalPathCalls) }
        t["millisecondsToRun:"] = { I, _, a in
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try I.value(of: a[0], [], "millisecondsToRun:")
            return makeInt(Int64((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
        }
        t["runLoopFor:"] = { I, _, a in
            let s = try I.argNum(a[0], "runLoopFor:").double
            RunLoop.main.run(until: Date(timeIntervalSinceNow: s))
            return nil
        }
        t["methodTypes:for:"] = { I, _, a in
            guard let o = a[1] else { throw I.makeError(STRuntimeError.self, "methodTypes:for: needs a receiver") }
            let sel = NSSelectorFromString(try I.argString(a[0], "methodTypes:for:"))
            return st_method_types(Unmanaged.passUnretained(o).toOpaque(), sel).map { String(cString: $0) as NSString }
        }
        // API metadata (constants, enum cases, C functions, block signatures from the SDK headers).
        t["apiNames:"] = { I, _, a in I.bridge.apiNames(try I.argString(a[0], "apiNames:")) }
        t["apiInfo:"] = { I, _, a in STAPIMetadata.shared.info(forName: try I.argString(a[0], "apiInfo:")).map { $0 as NSString } }
        t["version"] = { _, _, _ in STalkVersion.banner as NSString }
        registerAppEnvironment(&t)
    }

    static func registerTranscript(_ t: inout [String: Prim]) {
        t["show:"] = { I, r, a in I.output(I.displayString(a[0])); return r }
        t["showCr:"] = { I, r, a in I.output(I.displayString(a[0]) + "\n"); return r }
        t["display:"] = t["show:"]
        t["print:"] = { I, r, a in I.output(I.printString(a[0])); return r }
        t["cr"] = { I, r, _ in I.output("\n"); return r }
        t["nl"] = t["cr"]
        t["tab"] = { I, r, _ in I.output("\t"); return r }
        t["space"] = { I, r, _ in I.output(" "); return r }
        t["flush"] = { _, r, _ in r }
    }

    static func registerSmalltalk(_ t: inout [String: Prim]) {
        t["at:"] = { I, _, a in
            let k = try I.argString(a[0], "at:")
            guard let b = I.globals[k] else { throw I.makeError(STKeyNotFound.self, "global '\(k)' not found") }
            return b.value
        }
        t["at:put:"] = { I, _, a in I.setGlobal(try I.argString(a[0], "at:put:"), a[1]); return a[1] }
        t["at:ifAbsent:"] = { I, _, a in
            if let b = I.globals[try I.argString(a[0], "at:ifAbsent:")] { return b.value }
            return try I.value(of: a[1], [], "at:ifAbsent:")
        }
        t["includesKey:"] = { I, _, a in stBool(I.globals[try I.argString(a[0], "includesKey:")] != nil) }
        t["removeKey:"] = { I, _, a in
            let k = try I.argString(a[0], "removeKey:")
            guard let b = I.globals.removeValue(forKey: k) else { throw I.makeError(STKeyNotFound.self, "global '\(k)' not found") }
            return b.value
        }
        t["keys"] = { I, _, _ in NSMutableArray(array: I.globals.keys.sorted().map { $0 as NSString }) }
    }

    static func registerRef(_ t: inout [String: Prim]) {
        t["value"] = { _, r, _ in (r as! STRef).value }
        t["value:"] = { _, r, a in (r as! STRef).value = a[0]; return a[0] }
    }

    static func registerPointer(_ t: inout [String: Prim]) {
        func p(_ r: AnyObject?) -> STPointer { r as! STPointer }
        func checked(_ I: STInterpreter, _ r: AnyObject?, _ index: Int64) throws -> UnsafeMutableRawPointer {
            guard let a = p(r).address else { throw I.makeError(STRuntimeError.self, "NULL pointer dereference") }
            let pt = p(r).pointee
            if pt.isVoid || TypeEncoding.unsupportedReason(pt) != nil {
                throw I.makeError(STTypeMismatch.self, "cannot dereference a pointer to \(pt.displayName)")
            }
            return a + Int(index) * TypeEncoding.layout(pt).size
        }
        t["value"] = { I, r, _ in try Convert.load(p(r).pointee, from: try checked(I, r, 0), interp: I) }
        t["at:"] = { I, r, a in try Convert.load(p(r).pointee, from: try checked(I, r, try I.argInt(a[0], "at:")), interp: I) }
        t["value:"] = { I, r, a in
            let st = CallState(I, what: "Pointer value:")
            defer { st.cleanup() }
            try Convert.store(a[0], as: p(r).pointee, to: try checked(I, r, 0), state: st)
            return a[0]
        }
        t["at:put:"] = { I, r, a in
            let st = CallState(I, what: "Pointer at:put:")
            defer { st.cleanup() }
            try Convert.store(a[1], as: p(r).pointee, to: try checked(I, r, try I.argInt(a[0], "at:put:")), state: st)
            return a[1]
        }
        t["isNull"] = { _, r, _ in stBool(p(r).address == nil) }
        t["address"] = { _, r, _ in makeInt(Int64(Int(bitPattern: p(r).address))) }
    }

    static func registerAssociation(_ t: inout [String: Prim]) {
        t["key"] = { _, r, _ in (r as! STAssociation).key }
        t["value"] = { _, r, _ in (r as! STAssociation).value }
        t["value:"] = { _, r, a in (r as! STAssociation).value = a[0]; return a[0] }
    }

    static func registerCFunction(_ t: inout [String: Prim]) {
        let call: Prim = { I, r, a in try I.bridge.callC(r as! STCFunction, a) }
        t["value"] = call
        t["value:"] = call
        t["value:value:"] = call
        t["value:value:value:"] = call
        t["value:value:value:value:"] = call
        t["valueWithArguments:"] = { I, r, a in
            guard let arr = a[0] as? NSArray else { throw I.typeError("valueWithArguments:", "an Array", a[0]) }
            return try I.bridge.callC(r as! STCFunction, (0..<arrayCount(arr)).map { arrayAt(arr, $0) })
        }
        t["name"] = { _, r, _ in (r as! STCFunction).name as NSString }
        t["types"] = { _, r, _ in (r as! STCFunction).types as NSString }
    }

    static func registerContext(_ t: inout [String: Prim]) {
        t["sender"] = { _, r, _ in (r as! STContextRef).context?.sender.map { STContextRef($0) } }
        t["backtrace"] = { I, r, _ in
            var lines: [String] = []
            var c = (r as! STContextRef).context
            while let x = c { lines.append(x.positionDescription); c = x.sender }
            return lines.joined(separator: "\n") as NSString
        }
        t["receiver"] = { _, r, _ in (r as! STContextRef).context?.receiver }
    }
}

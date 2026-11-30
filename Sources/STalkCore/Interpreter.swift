import Foundation
import STShim

/// The s-talk interpreter. Main-thread only.
public final class STInterpreter {
    /// Receives errors caught at callback boundaries (block / IMP callbacks). Default: stderr.
    public var errorHandler: (STError) -> Void = { e in
        FileHandle.standardError.write(("[s-talk] error in callback: " + e.report + "\n").data(using: .utf8)!)
    }
    /// Receives warnings (e.g. callbacks arriving off the main thread). Default: stderr.
    public var warningHandler: (String) -> Void = { w in
        FileHandle.standardError.write(("[s-talk] warning: " + w + "\n").data(using: .utf8)!)
    }
    /// Destination of Transcript output. Default: stdout.
    public var transcriptOutput: (String) -> Void = { s in
        FileHandle.standardOutput.write(s.data(using: .utf8)!)
    }

    var current: STContext?
    var depth = 0
    /// Outgoing foreign calls (ObjC sends, C functions, ObjC blocks) of this interpreter that are active (main thread).
    var foreignDepth = 0
    /// An error or non-local return caught at a callback boundary while a foreign call was active (DESIGN 3.5 v0.2).
    /// Further callbacks are skipped while it is set; the nearest foreign call re-throws it when it returns to Swift.
    var pendingUnwind: Error?
    /// `sys` messages implemented by host libraries (e.g. `loadUI:owner:` from STalkUI), by selector.
    public var hostPrimitives: [String: (STInterpreter, [AnyObject?]) throws -> AnyObject?] = [:]
    /// Host tools (inspector, browser, workspace) installed by STalkKit; nil in the CLI.
    public weak var tools: STToolProvider?
    /// Maximum nesting of Smalltalk activations before raising a recursion error.
    public var maxDepth = 10_000
    var workspace: [String: Binding] = [:]
    public internal(set) var globals: [String: Binding] = [:]
    public private(set) var bridge: STBridge!
    /// Set by `requestInterrupt()` from any thread.
    let interruptFlag = st_flag_create()
    var pollCounter: UInt32 = 0
    var lastInterruptPoll: UInt64 = 0
    /// Host hook polled about every 50 ms while evaluating (STalkKit peeks the event queue for ⌘.). True = interrupt.
    public var interruptPoll: (() -> Bool)?
    /// Path of the file being filed in (class definitions record it).
    public internal(set) var currentFile: String?
    /// Identifies the current file load (see `removeStaleExtensions`).
    var loadStamp = 0
    /// Load groups by resolved root (project roots, `fileInDirectory:` folders): who defines which name.
    var loadGroups: [String: STLoadGroup] = [:]
    private var adhocSites: [String: SendSite] = [:]
    /// Source name of the unit being run (for `sys fileIn:` relative paths etc.).
    public var currentDirectory: String = FileManager.default.currentDirectoryPath

    // MARK: debugger state (see Debugger*.swift)

    /// The debugger (IDE). Nil: errors, `halt` and interrupts behave exactly as without a debugger.
    public weak var debugDelegate: STDebugDelegate? { didSet { debugDelegateChanged() } }
    /// True while a delegate is attached: `on:do:` and callback entries keep the handler stack only then
    /// (no cost without a debugger). Not cleared when a weak delegate goes away (harmless).
    var debugAttached = false
    /// Pause when an error is signalled that no handler catches (`sys debugOnError:`). `halt` pauses regardless.
    public var debugOnError = true
    /// Asked by `sys debugOnError: true` when no debugger is attached (STalkKit attaches one if allowed).
    public var debuggerRequested: (() -> Void)?
    /// Exception classes of the `on:do:` blocks whose protected block is running, innermost last.
    /// nil marks a callback boundary whose errors go to the error handler (outer handlers do not apply).
    var handlerStack: [AnyObject?] = []
    /// True while statement boundaries must call `debugStatement` (stepping, or an unwind waiting to be thrown).
    var debugStepping = false
    var debug = DebugState()
    /// Pauses waiting for a command (not part of `debug`, which is swapped while paused).
    var pauseDepth = 0

    public init() {
        bridge = STBridge(self)
        let sys = STSys()
        workspace["sys"] = Binding(name: "sys", value: sys, defined: true)
        globals["sys"] = Binding(name: "sys", value: sys, defined: true)
        globals["Transcript"] = Binding(name: "Transcript", value: STTranscript(), defined: true)
        globals["Smalltalk"] = Binding(name: "Smalltalk", value: STSmalltalk(), defined: true)
    }

    // MARK: compiling and running

    public func compile(_ text: String, name: String = "doIt", path: String? = nil) throws -> CompiledUnit {
        do {
            return try compileUnit(text, name: name, path: path)
        } catch let e as STSyntaxError {
            // A syntax error (parser or compiler) raised by running code (`sys evaluate:`, `sys fileIn:`) is an
            // unhandled error like any other; at the top level nothing runs, so this never pauses there.
            if debugAttached { debugErrorSignaled(e) }
            throw e
        }
    }

    private func compileUnit(_ text: String, name: String, path: String?) throws -> CompiledUnit {
        let src = SourceFile(name: name, text: text)
        src.path = path
        let unit = try Parser(src).parseUnit()
        for t in unit.temps {
            let b = workspaceBinding(t)
            if !b.defined { b.defined = true; b.value = nil }
        }
        let compiler = Compiler(self, src)
        var codes: [DoItCode] = []
        for s in unit.statements { codes.append(try compiler.compileDoIt([s])) }
        return CompiledUnit(source: src, statements: codes, comments: unit.comments)
    }

    /// Runs one compiled statement inside its own autorelease pool.
    public func run(_ code: DoItCode, receiver: AnyObject? = nil) throws -> AnyObject? {
        try run(code, receiver: receiver, outer: nil)
    }

    /// `outer`: the frame an expression is evaluated in (debugger); nil for top-level code.
    func run(_ code: DoItCode, receiver: AnyObject?, outer: STContext?) throws -> AnyObject? {
        if foreignDepth == 0 { pendingUnwind = nil }
        let top = depth == debug.depthBase
        if top { _ = st_flag_take(interruptFlag); lastInterruptPoll = DispatchTime.now().uptimeNanoseconds }
        defer { if top { debugTopLevelFinished() } }
        return try autoreleasepool {
            do {
                return try activate(code, receiver, outer: outer)
            } catch let u as Unwind {
                if u.isDebuggerUnwind { return try debugUnwindReachedRun(u, top: top, error: nil) }
                throw strayUnwind(u)
            } catch let e as STError where e.debugUnwind != nil {
                return try debugUnwindReachedRun(e.debugUnwind!, top: top, error: e)
            }
        }
    }

    /// Compiles `text` and runs its statements with `receiver` as self. Returns the unit too, so that callers
    /// can map error frames (whose source is `unit.source`) back to the text.
    public func evaluate(_ text: String, name: String, receiver: AnyObject?) throws -> (unit: CompiledUnit, value: AnyObject?) {
        let unit = try compile(text, name: name)
        var last: AnyObject? = nil
        for s in unit.statements { last = try run(s, receiver: receiver) }
        return (unit, last)
    }

    /// Compiles and runs all statements, returning the value of the last one.
    @discardableResult
    public func evaluate(_ text: String, name: String = "doIt") throws -> AnyObject? {
        let unit = try compile(text, name: name)
        var last: AnyObject? = nil
        for s in unit.statements { last = try run(s) }
        return last
    }

    func activate(_ code: DoItCode, _ receiver: AnyObject?, outer: STContext? = nil) throws -> AnyObject? {
        while true {
            try enter()
            let ctx = STContext(code: code.info, frameSize: code.frameSize, outer: outer, receiver: receiver, home: outer?.home, sender: current)
            current = ctx
            defer { current = ctx.sender; ctx.sender = nil; ctx.alive = false; depth -= 1 }
            do {
                var last: AnyObject? = nil
                for s in code.statements {
                    if debugStepping { try debugStatement(s, ctx) }
                    last = try s.eval(self, ctx)
                }
                return last
            } catch Unwind.nonLocalReturn(let v, let home) where home === ctx {
                return v
            } catch {
                switch debugFrameAction(error, ctx) {
                case .none: throw error
                case .restart: continue
                case .returnValue(let v): return v
                }
            }
        }
    }

    @inline(__always) func enter() throws {
        depth += 1
        if depth > maxDepth {
            depth -= 1
            // No pause here: the native stack is nearly exhausted and evaluations while paused would hit the limit too.
            throw makeError(STRuntimeError.self, "recursion too deep (more than \(maxDepth) nested activations)") { $0.debugPaused = true }
        }
        pollCounter &+= 1
        if pollCounter & 255 == 0 { try slowPollInterrupt(undoDepth: true) }
    }

    // MARK: interrupts

    /// Requests that the running evaluation stop with `Interrupted` (thread-safe; checked at sends and loop back-edges).
    public func requestInterrupt() { st_flag_set(interruptFlag) }

    /// True while Smalltalk code is running on the main thread.
    public var isEvaluating: Bool { depth > debug.depthBase }

    /// Cheap check at loop back-edges.
    @inline(__always) func pollInterrupt() throws {
        pollCounter &+= 1
        if pollCounter & 255 == 0 { try slowPollInterrupt(undoDepth: false) }
    }

    private func slowPollInterrupt(undoDepth: Bool) throws {
        var hit = st_flag_take(interruptFlag)
        if !hit, let hook = interruptPoll {
            let now = DispatchTime.now().uptimeNanoseconds
            if now &- lastInterruptPoll >= 50_000_000 {
                lastInterruptPoll = now
                hit = hook()
            }
        }
        if hit {
            switch debugInterruptPause() {
            case .resume: return
            case .unwind(let u):
                if undoDepth { depth -= 1 }
                throw u
            case .proceed: break
            }
            if undoDepth { depth -= 1 }
            throw makeError(STInterrupted.self, nil)
        }
    }

    func strayUnwind(_ u: Unwind) -> STError {
        switch u {
        case .nonLocalReturn: return makeError(STBlockCannotReturn.self, "non-local return to a context that is no longer active")
        case .handlerReturn: return makeError(STRuntimeError.self, "return: sent to an exception outside of its handler")
        case .retry: return makeError(STRuntimeError.self, "retry sent to an exception outside of its handler")
        case .restartFrame, .returnFromFrame: return makeError(STRuntimeError.self, "the frame chosen in the debugger is no longer active")
        case .terminate: return makeError(STRuntimeError.self, "evaluation terminated in the debugger")
        }
    }

    /// Called by callback boundaries (block trampolines, host targets) for anything thrown by the callback.
    /// Inside an outgoing foreign call on the main thread it becomes the pending unwind; otherwise the error handler gets it.
    public func callbackFailed(_ e: Error) {
        if !st_is_main_thread() {
            // Handlers (and IDE panes) are main-thread only.
            DispatchQueue.main.async { if !self.debugCallbackUnwind(e) { self.errorHandler(self.callbackError(e)) } }
            return
        }
        if foreignDepth > 0 {
            if pendingUnwind == nil { pendingUnwind = e }
            return
        }
        if debugCallbackUnwind(e) { return }
        errorHandler(callbackError(e))
    }

    /// True while a callback error / non-local return waits to be re-thrown (callbacks must not run).
    public var isUnwindPending: Bool { pendingUnwind != nil }

    @inline(__always) func foreignEnter() { foreignDepth += 1; st_foreign_enter() }

    /// Ends a foreign call: re-throws a pending unwind recorded by a callback during the call.
    @inline(__always) func foreignLeave() throws {
        foreignDepth -= 1
        st_foreign_leave()
        if let p = pendingUnwind {
            pendingUnwind = nil
            throw p
        }
    }

    /// Calls a Smalltalk block from a host callback (e.g. a control's action). Errors are routed like other callbacks.
    @discardableResult
    public func callbackValue(_ block: STBlock, _ args: [AnyObject?] = []) -> AnyObject? {
        if pendingUnwind != nil { return nil }
        var result: AnyObject? = nil
        let entry = callbackEnter()
        defer { callbackLeave(entry) }
        autoreleasepool {
            do {
                let n = block.numArgs
                result = try callBlock(block, Array(args.prefix(n)) + [AnyObject?](repeating: nil, count: max(0, n - args.count)))
            } catch {
                callbackFailed(error)
            }
        }
        return result
    }

    /// Sends a message from host code (an action or event of a loaded UI) like a callback: errors go to the
    /// error handler (or become a pending unwind inside an outer foreign call); answers nil on error.
    @discardableResult
    public func callbackSend(_ receiver: AnyObject?, _ selector: String, _ args: [AnyObject?]) -> AnyObject? {
        if pendingUnwind != nil { return nil }
        var result: AnyObject? = nil
        let entry = callbackEnter()
        defer { callbackLeave(entry) }
        autoreleasepool {
            do { result = try send(receiver, selector, args) } catch { callbackFailed(error) }
        }
        return result
    }

    /// Converts anything thrown inside a callback into an STError for the error handler.
    func callbackError(_ e: Error) -> STError {
        if let s = e as? STError { return s }
        if let u = e as? Unwind {
            switch u {
            case .nonLocalReturn: return makeError(STBlockCannotReturn.self, "non-local return (^) cannot cross a callback boundary")
            default: return strayUnwind(u)
            }
        }
        return makeError(STRuntimeError.self, "\(e)")
    }

    // MARK: variables

    func workspaceBinding(_ name: String) -> Binding {
        if let b = workspace[name] { return b }
        let b = Binding(name: name, defined: false)
        workspace[name] = b
        return b
    }

    public func setGlobal(_ name: String, _ v: AnyObject?) {
        if let b = globals[name] { b.value = v; b.defined = true } else { globals[name] = Binding(name: name, value: v, defined: true) }
    }

    public func workspaceValue(_ name: String) -> AnyObject? { workspace[name]?.value }

    // MARK: errors

    func backtrace() -> [String] {
        var lines: [String] = []
        var c = current
        while let ctx = c {
            if lines.count >= 40 { lines.append("..."); break }
            lines.append(ctx.positionDescription)
            c = ctx.sender
        }
        return lines
    }

    func frames() -> [STFrame] {
        var out: [STFrame] = []
        var c = current
        while let ctx = c, out.count < 40 {
            out.append(STFrame(name: ctx.code.name, source: ctx.code.source, offset: ctx.pos))
            c = ctx.sender
        }
        return out
    }

    /// Records the current backtrace in an error.
    /// Records the current backtrace in an error; this is also where the debugger may pause (before unwinding).
    func stamp(_ e: STError) {
        e.backtrace = backtrace()
        e.frames = frames()
        if debugAttached { debugErrorSignaled(e) }
    }

    func makeError<E: STError>(_ type: E.Type, _ msg: String?, _ configure: (E) -> Void) -> E {
        let e = type.init()
        e.messageText = msg
        configure(e)
        stamp(e)
        return e
    }

    func makeError<E: STError>(_ type: E.Type, _ msg: String?) -> E {
        let e = type.init()
        e.messageText = msg
        stamp(e)
        return e
    }

    func makeObjCError(_ exc: AnyObject) -> STError {
        if let ne = exc as? NSException {
            return makeError(STObjCException.self, "\(ne.name.rawValue): \(ne.reason ?? "")") { $0.exception = ne }
        }
        return makeError(STObjCException.self, "non-NSException object thrown: \(exc)")
    }

    // MARK: sending

    /// DESIGN 3.2: kind-specific primitives, Smalltalk-defined methods, generic object primitives, ObjC.
    func send(_ r: AnyObject?, _ args: [AnyObject?], _ site: SendSite) throws -> AnyObject? {
        let k = kindOf(r)
        if site.cachedKind != k {
            site.prim = Primitives.specific(k, site.selector)
            site.genericPrim = Primitives.generic(k, site.selector)
            site.cachedKind = k
        }
        if let p = site.prim { return try p(self, r, args) }
        guard let obj = r else { throw dnu(nil, site.selector) }
        if let m = smalltalkMethod(obj, site) { return try invokeMethod(m, obj, args) }
        if let p = site.genericPrim { return try p(self, r, args) }
        let v = try bridge.send(obj, args, site)
        if let x = v, x === STBridge.notUnderstood { throw dnu(obj, site.selector) }
        return v
    }

    /// `super foo`: Smalltalk methods above the method's class, then the ObjC superclass implementation
    /// (objc_msgSendSuper), then primitives.
    func sendSuper(_ r: AnyObject?, _ args: [AnyObject?], _ site: SendSite, _ ctx: STContext) throws -> AnyObject? {
        guard let m = ctx.home.method else { throw makeError(STRuntimeError.self, "super can only be used inside a method") }
        guard let obj = r else { throw dnu(nil, site.selector) }
        let defining: AnyClass = m.isClassSide ? object_getClass(m.owner.cls)! : m.owner.cls
        if let sup = class_getSuperclass(defining) {
            if let sm = STClassRegistry.shared.lookup(sup, site.selector) { return try invokeMethod(sm, obj, args) }
            if class_respondsToSelector(sup, site.objcSelector) { return try bridge.sendSuper(obj, sup, args, site.selector) }
        }
        if let p = Primitives.lookup(kindOf(obj), site.selector) { return try p(self, obj, args) }
        throw dnu(obj, site.selector)
    }

    /// Uncached send by selector name (used by primitives such as perform: and collection ops).
    public func send(_ r: AnyObject?, _ selector: String, _ args: [AnyObject?]) throws -> AnyObject? {
        let site: SendSite
        if let s = adhocSites[selector] { site = s } else { site = SendSite(selector); adhocSites[selector] = site }
        guard site.arity == args.count else {
            throw makeError(STRuntimeError.self, "#\(selector) expects \(site.arity) arguments but got \(args.count)")
        }
        if depth != debug.depthBase { return try send(r, args, site) }
        // A top-level send from host code ends like a top-level `run` (termination, stale commands, step state).
        defer { debugTopLevelFinished() }
        do {
            return try send(r, args, site)
        } catch let u as Unwind where u.isDebuggerUnwind {
            return try debugUnwindReachedRun(u, top: true, error: nil)
        } catch let e as STError where e.debugUnwind != nil {
            return try debugUnwindReachedRun(e.debugUnwind!, top: true, error: e)
        }
    }

    func callBlock(_ b: STBlock, _ args: [AnyObject?]) throws -> AnyObject? {
        let n = b.node
        guard args.count == n.params.count else {
            throw makeError(STRuntimeError.self, "block \(n.sourceText.prefix(40)) expects \(n.params.count) argument(s) but was given \(args.count)")
        }
        while true {
            try enter()
            let ctx = STContext(code: n.info, frameSize: n.frameSize, outer: b.outer, receiver: b.receiver, home: b.home, sender: current)
            for i in 0..<args.count { ctx.temps[i] = args[i] }
            current = ctx
            defer { current = ctx.sender; ctx.sender = nil; ctx.alive = false; depth -= 1 }
            do {
                var last: AnyObject? = nil
                for s in n.body {
                    if debugStepping { try debugStatement(s, ctx) }
                    last = try s.eval(self, ctx)
                }
                return last
            } catch {
                switch debugFrameAction(error, ctx) {
                case .none: throw error
                case .restart: continue
                case .returnValue(let v): return v
                }
            }
        }
    }

    func dnu(_ r: AnyObject?, _ sel: String) -> STError {
        if r == nil {
            return makeError(STMessageNotUnderstood.self, "nil does not understand #\(sel) (sending messages to nil is an error)")
        }
        var recv = printString(r)
        if recv.count > 60 { recv = String(recv.prefix(57)) + "..." }
        var msg = "\(recv) does not understand #\(sel)"
        let s = suggestions(for: r!, sel)
        if !s.isEmpty { msg += " (did you mean " + s.map { "#" + $0 }.joined(separator: ", ") + "?)" }
        return makeError(STMessageNotUnderstood.self, msg)
    }

    // MARK: helpers for primitives

    func dictKey(_ k: AnyObject) throws -> NSCopying {
        if let c = k as? NSCopying { return c }
        throw makeError(STTypeMismatch.self, "dictionary key \(printString(k)) does not conform to NSCopying")
    }
}

/// Host tools for `sys inspect:` / `sys browse:` / `sys showWorkspace` / `obj inspect` (implemented by STalkKit).
public protocol STToolProvider: AnyObject {
    func inspect(_ object: AnyObject?)
    func browse(_ classOrObject: AnyObject?)
    func showWorkspace()
    /// Instantiates a nib (or a .xib compiled with ibtool) with an owner; answers the top-level objects.
    func loadNib(_ path: String, owner: AnyObject?, interpreter: STInterpreter) throws -> AnyObject?
}

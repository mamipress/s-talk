import AppKit
import STalkCore

/// Installs `sys loadUI: path owner: obj` (and `sys loadUI: path`) into an interpreter.
/// Relative paths resolve against the file being filed in (`sys currentFile`), else the working directory.
public enum STUIRuntime {
    public static func install(_ interpreter: STInterpreter) {
        let load: (STInterpreter, String, AnyObject?) throws -> AnyObject? = { I, path, owner in
            nonisolated(unsafe) var result: Result<STUIInstance, Error> = .failure(STUIError("not loaded"))
            nonisolated(unsafe) let o = owner
            let full = I.absolutePathForTools(path)
            MainActor.assumeIsolated { result = Result { try STUILoader.load(path: full, owner: o, interpreter: I) } }
            do { return try result.get() } catch let e as STUIError {
                throw runtimeError(e.message)
            }
        }
        interpreter.hostPrimitives["loadUI:owner:"] = { I, a in try load(I, try pathArg(a[0], "loadUI:owner:"), a[1]) }
        interpreter.hostPrimitives["loadUI:"] = { I, a in try load(I, try pathArg(a[0], "loadUI:"), nil) }
    }

    static func pathArg(_ v: AnyObject?, _ sel: String) throws -> String {
        guard let s = v as? String else { throw runtimeError("sys \(sel) expects a path string") }
        return s
    }

    public static func runtimeError(_ message: String) -> STError {
        let e = STRuntimeError()
        e.messageText = message
        return e
    }
}

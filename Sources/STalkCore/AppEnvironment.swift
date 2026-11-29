import Foundation

/// Where the running program lives. Process-wide; the host of a packaged application (STalkRunner) fills it in.
/// Main thread only, like the interpreter.
public enum STAppEnvironment {
    /// True in an application made with `Packaging/make-app.sh` (false in the IDE and the CLI).
    public static var isBundledApp = false
    /// The project directory inside the application bundle (read-only once the app is signed).
    public static var resourcePath: String?
    /// Folder name under Application Support. nil: the bundle identifier, else the process name.
    public static var supportName: String?

    public static var effectiveSupportName: String {
        supportName ?? Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
    }

    /// `~/Library/Application Support/<name>/`, created when missing.
    public static func applicationSupportDirectory() throws -> String {
        let fm = FileManager.default
        let base = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = base.appendingPathComponent(effectiveSupportName, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }
}

extension Primitives {
    /// `sys isBundledApp` / `sys resourcePath` / `sys applicationSupportDirectory`.
    static func registerAppEnvironment(_ t: inout [String: Prim]) {
        t["isBundledApp"] = { _, _, _ in stBool(STAppEnvironment.isBundledApp) }
        // Not bundled: the directory of the file being loaded, else the working directory (same base as relative paths).
        t["resourcePath"] = { I, _, _ in (STAppEnvironment.resourcePath ?? I.currentDirectory) as NSString }
        t["applicationSupportDirectory"] = { I, _, _ in
            do { return try STAppEnvironment.applicationSupportDirectory() as NSString } catch {
                throw I.makeError(STRuntimeError.self, "cannot create the Application Support directory: \(error.localizedDescription)")
            }
        }
    }
}

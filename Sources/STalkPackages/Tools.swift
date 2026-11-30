import Foundation
import STalkCore

/// Cancels a package operation from another thread: the running tool is terminated and the next step throws.
public final class STPackageCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var running: Process?

    public init() {}

    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    public func cancel() {
        lock.lock()
        cancelled = true
        let p = running
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    func check() throws { if isCancelled { throw STPackageError("cancelled") } }

    func setRunning(_ p: Process?) { lock.lock(); running = p; lock.unlock() }
}

/// Runs external tools (`git`, `ditto`) without a shell. Package code is never executed.
struct ToolRunner {
    let cancellation: STPackageCancellation

    struct Result { let status: Int32; let output: String; let errorOutput: String }

    @discardableResult
    func run(_ tool: String, _ args: [String], in dir: String? = nil, check: Bool = true) throws -> Result {
        try cancellation.check()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        if let d = dir { p.currentDirectoryURL = URL(fileURLWithPath: d) }
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"   // fail instead of waiting for a password
        env["LC_ALL"] = "C"
        // No command-running transports (ext::, fd::), whatever the user's git configuration says.
        env["GIT_ALLOW_PROTOCOL"] = "https:http:ssh:git:file"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { throw STPackageError("cannot run \(tool): \(error.localizedDescription)") }
        cancellation.setRunning(p)
        // Read both pipes concurrently so that a full pipe cannot block the tool.
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()
        cancellation.setRunning(nil)
        try cancellation.check()
        let r = Result(status: p.terminationStatus, output: String(decoding: outData, as: UTF8.self), errorOutput: String(decoding: errData, as: UTF8.self))
        if check && r.status != 0 {
            let detail = r.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw STPackageError("\((tool as NSString).lastPathComponent) \(args.first ?? "") failed" + (detail.isEmpty ? "" : ": \(detail)"))
        }
        return r
    }
}

/// Finds `git`. On a Mac without the Command Line Tools `/usr/bin/git` is only a stub that offers to install them,
/// so it counts as missing unless `xcode-select -p` succeeds.
public enum GitLocator {
    public static func find(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let fm = FileManager.default
        let dirs = (environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init) + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        for d in dirs {
            let p = (d as NSString).appendingPathComponent("git")
            guard fm.isExecutableFile(atPath: p) else { continue }
            if p == "/usr/bin/git" && !commandLineToolsInstalled() { continue }
            return p
        }
        return nil
    }

    public static func commandLineToolsInstalled() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        p.arguments = ["-p"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    public static let missingMessage = "git is not available on this Mac. Install the Command Line Tools (run `xcode-select --install`) "
        + "to use git packages; zip and path packages work without git."
}

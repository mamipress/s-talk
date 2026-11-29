import AppKit
import STalkCore

/// `sys loadNib: 'Name.nib' owner: anObject` (also `.xib`, compiled with `xcrun ibtool` into a temporary directory).
/// Outlets connect to Smalltalk slots through KVC; actions call Smalltalk methods through their IMPs.
@MainActor
enum NibLoader {
    static func load(_ path: String, owner: AnyObject?, interpreter I: STInterpreter) throws -> NSArray {
        var nibPath = path
        if path.hasSuffix(".xib") { nibPath = try compileXib(path, interpreter: I) }
        guard FileManager.default.fileExists(atPath: nibPath) else { throw error(I, "nib not found: \(nibPath)") }
        let dir = (nibPath as NSString).deletingLastPathComponent
        let name = ((nibPath as NSString).lastPathComponent as NSString).deletingPathExtension
        guard let bundle = Bundle(path: dir), let nib = NSNib(nibNamed: name, bundle: bundle) else {
            throw error(I, "could not read nib \(nibPath)")
        }
        var objects: NSArray? = nil
        guard nib.instantiate(withOwner: owner, topLevelObjects: &objects) else { throw error(I, "could not instantiate nib \(nibPath)") }
        return objects ?? NSArray()
    }

    /// Path of `xcrun`, or nil when the developer tools are not installed.
    static var xcrunAvailable: Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/xcrun") }

    /// Compiles a .xib with ibtool; answers the path of the .nib.
    static func compileXib(_ xib: String, interpreter I: STInterpreter) throws -> String {
        guard xcrunAvailable else { throw error(I, "cannot compile \(xib): xcrun (Xcode command line tools) is not available") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("s-talk-nibs-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(((xib as NSString).lastPathComponent as NSString).deletingPathExtension + ".nib").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["ibtool", "--compile", out, xib]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { throw self.error(I, "could not run ibtool: \(error.localizedDescription)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: out) else {
            throw self.error(I, "ibtool failed for \(xib): " + (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return out
    }

    private static func error(_ I: STInterpreter, _ msg: String) -> STError {
        let e = STRuntimeError()
        e.messageText = msg
        return e
    }
}

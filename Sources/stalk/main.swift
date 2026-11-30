import Foundation
import STalkCore

func writeOut(_ s: String) { FileHandle.standardOutput.write(s.data(using: .utf8)!) }
func writeErr(_ s: String) { FileHandle.standardError.write(s.data(using: .utf8)!) }

let usage = """
usage: stalk -e <expression>     evaluate an expression and print its value
       stalk <file.st>           run a file (class definitions and statements) and print the value of its last statement
       stalk <directory>         load a project folder: the packages in Packages/ (definitions only), then every
                                 other .st file below it (superclasses first, main.st last)
       stalk                     interactive REPL (reads stdin)
       stalk pkg <command>       manage the packages of a project (add, install, update, remove, list, check;
                                 `stalk pkg --help`)
options: --no-fast-path          use the general libffi path for every ObjC send
         --repl-input <file>     run the REPL reading lines from <file> instead of stdin (testing aid)

"""

if ProcessInfo.processInfo.environment["STALK_CRASH_TRACE"] != nil || CommandLine.arguments.contains("--crash-trace") {
    var ss = stack_t()
    ss.ss_sp = UnsafeMutableRawPointer.allocate(byteCount: 1 << 20, alignment: 16)
    ss.ss_size = 1 << 20
    ss.ss_flags = 0
    sigaltstack(&ss, nil)
    var sa = sigaction()
    sa.__sigaction_u.__sa_handler = { sig in
        let msg = "\n*** crash signal \(sig)\n"
        msg.withCString { _ = write(2, $0, strlen($0)) }
        let buf = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 48)
        let n = backtrace(buf, 48)
        backtrace_symbols_fd(buf, n, 2)
        _exit(139)
    }
    sa.sa_flags = SA_ONSTACK
    sigaction(SIGSEGV, &sa, nil)
    sigaction(SIGBUS, &sa, nil)
}
var args = Array(CommandLine.arguments.dropFirst()).filter { $0 != "--crash-trace" }
let interp = STInterpreter()
if let i = args.firstIndex(of: "--no-fast-path") { interp.bridge.fastPathEnabled = false; args.remove(at: i) }
var replInput: [String]? = nil
if let i = args.firstIndex(of: "--repl-input"), i + 1 < args.count {
    guard let text = try? String(contentsOfFile: args[i + 1], encoding: .utf8) else {
        FileHandle.standardError.write("stalk: cannot read \(args[i + 1])\n".data(using: .utf8)!)
        exit(2)
    }
    replInput = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) + "\n" }
    args.removeSubrange(i...(i + 1))
}

/// Runs a whole unit; returns the process exit code.
func runUnit(_ text: String, name: String) -> Int32 {
    do {
        let unit = try interp.compile(text, name: name)
        var last: AnyObject? = nil
        for s in unit.statements { last = try interp.run(s) }
        writeOut(interp.printString(last) + "\n")
        return 0
    } catch let e as STError {
        writeErr(e.report + "\n")
        return 1
    } catch {
        writeErr("Error: \(error)\n")
        return 1
    }
}

func repl() -> Int32 {
    let tty = replInput == nil && isatty(0) != 0
    var buffer = ""
    var lines = replInput?.makeIterator()
    func nextLine() -> String? { lines != nil ? lines!.next() : readLine(strippingNewline: false) }
    if tty { writeOut("\(STalkVersion.banner). End with Ctrl-D.\nst> ") }
    while let line = nextLine() {
        buffer += line
        do {
            let unit = try interp.compile(buffer, name: "repl")
            buffer = ""
            if unit.statements.isEmpty { if tty { writeOut("st> ") }; continue }
            var last: AnyObject? = nil
            do {
                for s in unit.statements { last = try interp.run(s) }
                writeOut(interp.printString(last) + "\n")
            } catch let e as STError {
                writeErr(e.report + "\n")
            }
        } catch let e as STSyntaxError where e.incomplete {
            // keep reading
        } catch let e as STError {
            writeErr(e.report + "\n")
            buffer = ""
        } catch {
            writeErr("Error: \(error)\n")
            buffer = ""
        }
        if tty { writeOut(buffer.isEmpty ? "st> " : "... ") }
    }
    if !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        // flush an incomplete final statement to report its error
        return runUnit(buffer, name: "repl")
    }
    return 0
}

if args.first == "pkg" { exit(runPackageCommand(Array(args.dropFirst()), interpreter: interp)) }

var code: Int32 = 0
if args.first == "-h" || args.first == "--help" {
    writeOut(usage)
} else if args.first == "-e" {
    let expr = args.dropFirst().joined(separator: " ")
    if expr.isEmpty { writeErr(usage); code = 2 } else { code = runUnit(expr, name: "-e") }
} else if let path = args.first {
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else {
        writeErr("stalk: cannot read \(path)\n")
        exit(2)
    }
    do {
        let v = isDir.boolValue ? try interp.fileInDirectory(path) : try interp.fileIn(path)
        writeOut(interp.printString(v) + "\n")
    } catch let e as STError {
        writeErr(e.report + "\n")
        code = 1
    } catch {
        writeErr("Error: \(error)\n")
        code = 1
    }
} else {
    code = repl()
}
exit(code)

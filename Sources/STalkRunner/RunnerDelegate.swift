import AppKit
import STalkCore
import STalkKit
import STalkSwiftUIX
import STalkUI

@MainActor
final class RunnerDelegate: NSObject, NSApplicationDelegate {
    let options: RunnerOptions
    let errors: RunnerErrors

    /// printString of the value of `--script`, and whether it failed.
    private(set) var scriptResult: String?
    private(set) var scriptFailed = false

    init(options: RunnerOptions) {
        self.options = options
        errors = RunnerErrors(appName: options.appName)
        errors.quiet = options.selfCheck
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let stalk = STalk.shared
        let I = stalk.interpreter
        STalkSwiftUIX.register()
        STUIRuntime.install(I)
        // Callback errors: Transcript (visible with the developer switch) plus log and alert.
        let toTranscript = I.errorHandler
        I.errorHandler = { [errors] e in
            toTranscript(e)
            MainActor.assumeIsolated { errors.callbackError(e) }
        }
        NSApp.mainMenu = RunnerMenus.build(appName: options.appName, developer: options.developer)
        // A distributed app never shows the debugger; the developer switch enables it.
        // Non-interactive runs (--selfcheck, --selfcheck-shots) must never wait in a debugger window.
        stalk.debuggerAllowed = options.developer && !options.selfCheck && options.selfCheckShots == nil
        if stalk.debuggerAllowed { stalk.enableDebugger() }

        guard let dir = options.projectDirectory else {
            errors.startupFailure("“\(options.appName)” cannot start.", "The application contains no project (Contents/Resources/Project).")
        }
        STAppEnvironment.isBundledApp = options.bundled
        STAppEnvironment.resourcePath = dir
        // Relative paths outside of file loading (e.g. in button handlers) resolve against the project.
        I.currentDirectory = dir
        if options.developer { stalk.showTranscript() }
        do {
            try I.fileInDirectory(dir)
        } catch is STTerminated {
            NSApp.terminate(nil)   // terminated in the debugger (developer mode)
            return
        } catch let e as STError {
            errors.startupFailure("“\(options.appName)” could not start.", e.report)
        } catch {
            errors.startupFailure("“\(options.appName)” could not start.", "\(error)")
        }
        NSApp.activate(ignoringOtherApps: true)
        if let script = options.script {
            do { scriptResult = I.printString(try I.fileIn(script)) } catch let e as STError {
                scriptFailed = true
                errors.callbackError(e)
            } catch { scriptFailed = true }
        }
        if options.selfCheck { RunnerSelfCheck.start(self) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        options.quitWhenLastWindowCloses && !options.selfCheck
    }

    /// Quit asks every window like Close does (`windowShouldClose:` of its delegate), so unsaved work is not lost.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !STalk.shared.debuggerAllowsTermination() { return .terminateCancel }
        for w in sender.windows where w.isVisible && !(w is NSPanel) {
            if let d = w.delegate, d.responds(to: #selector(NSWindowDelegate.windowShouldClose(_:))), d.windowShouldClose?(w) == false {
                return .terminateCancel
            }
        }
        return .terminateNow
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

import Foundation
import CoreServices

/// A project: a directory of `.st` files loaded into one interpreter, reloaded live when files change.
///
/// Reload rule: when a file is re-filed-in (`reload`, the watcher, the IDE's Accept), its class definitions and
/// `extend` blocks are applied; other top-level statements are NOT re-run (the transcript says how many were skipped).
/// A file that fails to compile or apply leaves the previously loaded definitions in place.
public final class STProject {
    public let root: String
    public unowned let interpreter: STInterpreter
    /// Called on the main thread after a file was (re)loaded by the watcher or `reload` (error nil on success).
    public var onReload: ((String, STError?) -> Void)?
    /// Debounce interval of the file watcher.
    public var debounce: TimeInterval = 0.2
    private var stream: FSEventStreamRef?
    private var pendingPaths = Set<String>()
    private var debounceItem: DispatchWorkItem?
    /// Text last applied per file: events for unchanged content (e.g. our own saves) are ignored.
    private var applied: [String: String] = [:]
    /// What each file of the project defines (name collisions, STAGE7-PACKAGES-DESIGN 8.1).
    private let group: STLoadGroup

    public init(root: String, interpreter: STInterpreter) {
        self.interpreter = interpreter
        self.root = (interpreter.absolutePath(root) as NSString).resolvingSymlinksInPath
        group = interpreter.beginLoadGroup(root: self.root)
    }

    deinit {
        stopWatching()
        group.drop()
    }

    /// The project's `.st` files: the application's, then the packages' (see `STProjectLayout`).
    public var files: [String] { STProjectLayout.allFiles(root: root) }

    /// True when the last `load` / `reload` was terminated in the debugger (not an error; nothing was reported).
    public private(set) var lastLoadTerminated = false

    /// Loads the packages of `Packages/` (definitions only, dependency order), then the application's files
    /// (definitions and statements). Each failing file or package problem is reported to the error handler;
    /// returns the errors.
    @discardableResult
    public func load() -> [STError] {
        lastLoadTerminated = false
        var errors: [STError] = []
        func report(_ e: STError) { errors.append(e); interpreter.errorHandler(e) }
        let plan = ProjectLoadPlan(root: root)
        for p in plan.problems { report(interpreter.makeError(STRuntimeError.self, p.message)) }
        plan.warnings.forEach(interpreter.warningHandler)
        var units: [CompiledUnit] = []
        for f in plan.allFiles {
            do { units.append(try interpreter.compileFile(f)) } catch let e as STError { report(e) } catch {}
        }
        // Files defining the same name as another file are not run (both of them); one error per collision.
        let (runnable, collisions) = interpreter.checkGroupLoad(units, in: group)
        collisions.forEach(report)
        do {
            let appUnits = try interpreter.runPackages(plan, units: runnable) { report($0) }
            for u in runnable where !appUnits.contains(where: { $0 === u }) { noteLoaded(u) }
            let order: [CompiledUnit]
            do { order = try interpreter.loadOrder(appUnits) } catch let e as STError { report(e); order = appUnits }
            for u in order {
                do {
                    try interpreter.runFile(u)
                    noteLoaded(u)
                } catch let e as STError { report(e) }
            }
        } catch is STTerminated {
            lastLoadTerminated = true   // terminated in the debugger: stop loading, nothing to report
        } catch {}
        return errors
    }

    private func noteLoaded(_ u: CompiledUnit) {
        if let p = u.source.path { applied[norm(p)] = (try? String(contentsOfFile: p, encoding: .utf8)) }
    }

    /// Re-files-in one file: applies its definitions only (see the type comment). A file that would define a name
    /// another project file defines is not applied at all (`STNameCollision`). Returns the error, if any
    /// (also passed to the error handler unless `report` is false).
    @discardableResult
    public func reload(_ path: String, report: Bool = true) -> STError? {
        let full = norm(path)
        var failure: STError? = nil
        lastLoadTerminated = false
        do {
            let unit = try interpreter.compileFile(full)
            _ = try interpreter.runGroupMember(unit, file: full, in: group, definitionsOnly: true)
            applied[full] = try? String(contentsOfFile: full, encoding: .utf8)
            let skipped = unit.plainStatementCount
            interpreter.transcriptOutput("reloaded \((full as NSString).lastPathComponent)" +
                (skipped > 0 ? " (\(skipped) top-level statement\(skipped == 1 ? "" : "s") not re-run)" : "") + "\n")
        } catch is STTerminated {
            failure = nil
            lastLoadTerminated = true
        } catch let e as STError {
            failure = e
        } catch {
            let e = STRuntimeError(); e.messageText = "\(error)"; failure = e
        }
        if let e = failure, report { interpreter.errorHandler(e) }
        onReload?(full, failure)
        return failure
    }

    /// Loads the named packages of `Packages/` into the running interpreter after they were added or updated
    /// (definitions only, dependency order, the run-time collision check of `reload`). Each error is reported to
    /// the error handler; returns the errors.
    @discardableResult
    public func loadPackages(_ names: Set<String>) -> [STError] {
        var errors: [STError] = []
        func report(_ e: STError) { errors.append(e); interpreter.errorHandler(e) }
        let (folders, problems) = STProjectLayout.ordered(STProjectLayout.packageFolders(root: root).0)
        for p in problems where names.contains(where: { p.message.contains($0) }) { report(interpreter.makeError(STRuntimeError.self, p.message)) }
        lastLoadTerminated = false
        for folder in folders where names.contains(folder.name) {
            var units: [CompiledUnit] = []
            for f in STProjectLayout.packageFiles(folder) {
                do { units.append(try interpreter.compileFile(f)) } catch let e as STError { report(e) } catch {}
            }
            let order: [CompiledUnit]
            do { order = try interpreter.loadOrder(units, mainLast: false) } catch let e as STError { report(e); continue } catch { continue }
            for u in order {
                guard let p = u.source.path else { continue }
                let full = norm(p)
                do {
                    _ = try interpreter.runGroupMember(u, file: full, in: group, definitionsOnly: true)
                    applied[full] = try? String(contentsOfFile: full, encoding: .utf8)
                    interpreter.transcriptOutput("loaded \(u.source.name) (package \(folder.name))\n")
                    onReload?(full, nil)
                } catch is STTerminated {
                    lastLoadTerminated = true
                    return errors
                } catch let e as STError { report(e) } catch {}
            }
        }
        return errors
    }

    /// Records that `text` is what is on disk for `path` (so the watcher does not reload it again).
    public func noteApplied(_ path: String, text: String) { applied[norm(path)] = text }

    /// Absolute path with symlinks (and /private) resolved, as FSEvents reports it.
    func norm(_ p: String) -> String { (interpreter.absolutePath(p) as NSString).resolvingSymlinksInPath }

    // MARK: watching (FSEvents, delivered on the main queue)

    public var isWatching: Bool { stream != nil }

    public func startWatching() {
        guard stream == nil else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, paths, _, _ in
            let me = Unmanaged<STProject>.fromOpaque(info!).takeUnretainedValue()
            let arr = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as! [String]
            me.filesChanged(Array(arr.prefix(count)))
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, cb, &ctx, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }

    public func stopWatching() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }

    private func filesChanged(_ paths: [String]) {
        for p in paths where p.hasSuffix(".st") { pendingPaths.insert(norm(p)) }
        guard !pendingPaths.isEmpty else { return }
        debounceItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flush() }
        debounceItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    /// Reloads changed files now (normally called by the debounced watcher).
    public func flush() {
        let paths = pendingPaths.sorted()
        pendingPaths.removeAll()
        // Only files the project loads (not e.g. a vendored copy of a package that has its own stalk.json).
        let loadable = Set(files.map(norm))
        for p in paths where loadable.contains(p) {
            guard let text = try? String(contentsOfFile: p, encoding: .utf8) else { continue }  // deleted
            if applied[p] == text { continue }
            reload(p)
        }
    }
}

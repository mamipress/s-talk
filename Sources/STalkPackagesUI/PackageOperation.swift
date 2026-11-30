import AppKit
import STalkCore
import STalkKit
@preconcurrency import STalkPackages

/// One change of a project's packages: prepare (resolve and fetch; a background thread, with a progress sheet and
/// Cancel) → plan (main thread) → confirmation sheet → apply → load the new definitions into the running interpreter.
@MainActor
public final class PackageOperation {
    public enum Kind {
        case add(STAddRequest)
        case update([String])
        case remove(String)
        case install

        var progressTitle: String {
            switch self {
            case .add: return "Adding a package…"
            case .update(let n): return n.isEmpty ? "Updating all packages…" : "Updating \(n.joined(separator: ", "))…"
            case .remove(let n): return "Removing \(n)…"
            case .install: return "Installing packages…"
            }
        }
    }

    unowned let owner: PackagesWindowController
    public let kind: Kind
    public let cancellation = STPackageCancellation()
    let manager: STPackageManager
    /// The progress sheet while preparing (selftests).
    public private(set) var progressSheet: PackageProgressSheet?
    /// The confirmation sheet (selftests).
    public private(set) var planSheet: PackagePlanSheet?
    /// What the installed packages defined before the change (to tell what an update drops).
    private var before: [String: STDefinitionSummary] = [:]

    init(owner: PackagesWindowController, kind: Kind) {
        self.owner = owner
        self.kind = kind
        manager = owner.makeManager(cancellation)
    }

    func start(force: Bool) {
        manager.force = force
        let sheet = PackageProgressSheet(title: kind.progressTitle) { [weak self] in self?.cancel() }
        progressSheet = sheet
        owner.window?.beginSheet(sheet.window) { _ in }
        manager.progress = { [weak sheet] s in
            DispatchQueue.main.async { MainActor.assumeIsolated { sheet?.detail = s.prefix(1).uppercased() + s.dropFirst() + "…" } }
        }
        let m = manager, k = kind
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try PackageOperation.prepare(m, k) }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.prepared(result) } }
        }
    }

    nonisolated static func prepare(_ m: STPackageManager, _ k: Kind) throws -> STPreparedChange {
        switch k {
        case .add(let r): return try m.prepareAdd(r)
        case .update(let names): return try m.prepareUpdate(names)
        case .remove(let n): return try m.prepareRemove(n)
        case .install: return try m.prepareInstall()
        }
    }

    public func cancel() {
        cancellation.cancel()
        progressSheet?.detail = "Cancelling…"
    }

    private func endProgress() {
        if let s = progressSheet { owner.window?.endSheet(s.window) }
        progressSheet = nil
    }

    private func finish(_ text: String, error: Bool = false) {
        owner.operationEnded(self)
        owner.report(text, error: error)
    }

    private func prepared(_ result: Result<STPreparedChange, Error>) {
        endProgress()
        switch result {
        case .failure(let e):
            if cancellation.isCancelled { finish("Cancelled. Nothing was changed.") } else { finish("\(e)", error: true) }
        case .success(let p):
            if cancellation.isCancelled { manager.discard(p); finish("Cancelled. Nothing was changed."); return }
            let interpreter = STalk.shared.interpreter
            let packages = (owner.root as NSString).appendingPathComponent(STProjectLayout.packagesFolder)
            before = (try? interpreter.packagePreview(root: owner.root, packagesDirectory: packages))?.summaries ?? [:]
            let plan: STPackagePlan
            do { plan = try manager.plan(p, interpreter: interpreter) } catch {
                manager.discard(p)
                finish("\(error)", error: true)
                return
            }
            if plan.changes.isEmpty && plan.canApply && plan.prepared.notes.isEmpty && !p.manifestChanged {
                manager.discard(p)
                finish("Packages/ already matches stalk.json and stalk.lock; nothing to do.")
                return
            }
            let sheet = PackagePlanSheet(plan: plan, before: before, root: owner.root) { [weak self] apply in
                self?.planAnswered(plan, apply: apply)
            }
            planSheet = sheet
            owner.window?.beginSheet(sheet.window) { _ in }
        }
    }

    private func planAnswered(_ plan: STPackagePlan, apply: Bool) {
        if let s = planSheet { owner.window?.endSheet(s.window) }
        planSheet = nil
        guard apply else {
            manager.discard(plan.prepared)
            finish("Nothing was changed.")
            return
        }
        do { try manager.apply(plan) } catch {
            manager.discard(plan.prepared)
            finish("\(error)", error: true)
            return
        }
        afterApply(plan)
    }

    /// Loads added and updated packages (definitions only, through the project's reload path) and tells what stays
    /// loaded although it was removed (classes cannot be unloaded).
    private func afterApply(_ plan: STPackagePlan) {
        let touched = Set(plan.changes.filter { $0.kind != .remove }.map { $0.name })
        var removed: [String] = [], updated: [String] = []
        var dropped: [String] = []
        for c in plan.changes {
            let old = before[c.name] ?? STDefinitionSummary()
            switch c.kind {
            case .remove:
                let names = PackageOperation.condense(PackageOperation.names(old))
                if !names.isEmpty { removed.append(c.name); dropped += names }
            case .update, .reinstall:
                let new = plan.summaries[c.name] ?? STDefinitionSummary()
                let kept = Set(PackageOperation.names(new))
                let gone = PackageOperation.condense(PackageOperation.names(old).filter { !kept.contains($0) })
                if !gone.isEmpty { updated.append(c.name); dropped += gone }
            case .add: break
            }
        }
        let pw = owner.projectWindow
        let errors = pw?.project.loadPackages(touched) ?? []
        pw?.showAnotherFileIfCurrentIsGone()
        pw?.refreshOutline()
        if !dropped.isEmpty, let pw {
            var what: [String] = []
            if !removed.isEmpty { what.append("removing " + PackageOperation.list(removed, limit: 4)) }
            if !updated.isEmpty { what.append("updating " + PackageOperation.list(updated, limit: 4)) }
            let verb = dropped.count == 1 ? "stays" : "stay"
            pw.showNotice("Restart s-talk to finish \(what.joined(separator: " and ")): \(PackageOperation.list(dropped, limit: 4)) \(verb) loaded "
                          + "in the running program until then (classes cannot be unloaded).")
        }
        let summary = plan.changes.map { PackageOperation.describe($0) }.joined(separator: "; ")
        let loaded = touched.isEmpty ? "" : " Loaded into the running program."
        if errors.isEmpty {
            finish((summary.isEmpty ? "Wrote stalk.lock." : summary + ".") + loaded)
        } else {
            finish((summary.isEmpty ? "" : summary + ". ") + "\(errors.count) error\(errors.count == 1 ? "" : "s") while loading; see the project window.", error: true)
        }
    }

    /// Classes and methods a package defines, as shown to people: `GRGreeter`, `NSString>>gr_shout`, `GRGreeter class>>new`.
    static func names(_ s: STDefinitionSummary) -> [String] {
        var out = s.classes
        for (cls, sels) in s.extensions.sorted(by: { $0.key < $1.key }) { out += sels.map { "\(cls)>>\($0)" } }
        for (cls, sels) in s.classMethods.sorted(by: { $0.key < $1.key }) { out += sels.map { "\(cls)>>\($0)" } }
        return out
    }

    /// Drops the methods of classes that are in the list as a whole.
    static func condense(_ names: [String]) -> [String] {
        let classes = Set(names.filter { !$0.contains(">>") })
        return names.filter { n in
            guard let r = n.range(of: ">>") else { return true }
            var cls = String(n[..<r.lowerBound])
            if cls.hasSuffix(" class") { cls.removeLast(6) }
            return !classes.contains(cls)
        }
    }

    /// "A", "A and B", "A, B, C and 2 more".
    static func list(_ items: [String], limit: Int) -> String {
        let shown = Array(items.prefix(limit))
        let rest = items.count - shown.count
        if rest > 0 { return shown.joined(separator: ", ") + " and \(rest) more" }
        if shown.count <= 1 { return shown.first ?? "" }
        return shown.dropLast().joined(separator: ", ") + " and " + shown.last!
    }

    static func describe(_ c: STPackageChange) -> String {
        switch c.kind {
        case .add: return "Added \(c.name) \(c.to ?? "")"
        case .update: return c.from == c.to ? "Updated \(c.name) \(c.to ?? "") (new contents)" : "Updated \(c.name) \(c.from ?? "?") → \(c.to ?? "?")"
        case .remove: return "Removed \(c.name)" + (c.from.map { " \($0)" } ?? "")
        case .reinstall: return "Installed \(c.name) \(c.to ?? "")"
        }
    }
}

// Only handed to the background thread that prepares the change.
extension PackageOperation.Kind: @unchecked Sendable {}

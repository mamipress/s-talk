import AppKit
import STalkCore

/// The detail text of the selected package: description, license, source, classes, extensions, dependencies.
enum PackageDetail {
    static func text(for row: PackageRow?, in s: PackageSnapshot, projectName: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = NSFont.systemFont(ofSize: 12)
        let bold = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let label = NSFont.systemFont(ofSize: 12, weight: .medium)
        func add(_ t: String, _ f: NSFont = body, _ c: NSColor = .labelColor) {
            out.append(NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: c]))
        }
        func field(_ name: String, _ value: String) {
            add(name + ": ", label, .secondaryLabelColor)
            add(value + "\n")
        }
        if let e = s.readError {
            add(e + "\n\n", body, .systemRed)
        }
        guard let r = row else {
            add(s.rows.isEmpty ? "No packages. Click Add… to add one." : "Select a package.", body, .secondaryLabelColor)
            return out
        }
        let folder = s.folders.first { $0.name == r.name }
        let m = folder?.manifest
        add(r.name + (r.version == "—" ? "" : " " + r.version), bold)
        if let d = m?.description, !d.isEmpty { add(" — " + d, bold, .secondaryLabelColor) }
        add("\n")
        field("License", m?.license ?? "not given")
        field("Source", r.source)
        field("Status", r.status)
        guard folder != nil else {
            add("\nThe package is not in Packages/. Click Install to fetch it.\n", body, .secondaryLabelColor)
            return out
        }
        let sum = s.summaries[r.name]
        field("Classes", sum.map { $0.classes.isEmpty ? "none" : $0.classes.joined(separator: ", ") } ?? "—")
        if let sum, !sum.extensions.isEmpty {
            let parts = sum.extensions.keys.sorted().map { k -> String in
                let sels = sum.extensions[k]!
                return "\(k) (\(sels.count) method\(sels.count == 1 ? "" : "s"): \(sels.joined(separator: " ")))"
            }
            field("Extensions", parts.joined(separator: ", "))
        } else {
            field("Extensions", "none")
        }
        let deps = folder?.dependencies ?? []
        field("Depends on", deps.isEmpty ? "nothing" : deps.joined(separator: ", "))
        var by: [String] = []
        if s.manifest?.dependencies[r.name] != nil { by.append("\(s.manifest?.name ?? projectName) (the application)") }
        by += s.folders.filter { $0.dependencies.contains(r.name) }.map { $0.name }
        field("Required by", by.isEmpty ? "nothing" : by.joined(separator: ", "))
        return out
    }
}

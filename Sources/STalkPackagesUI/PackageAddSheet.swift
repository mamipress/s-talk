import AppKit
import UniformTypeIdentifiers
import STalkPackages

/// The Add… sheet: where the package comes from (Git URL, ZIP URL or file, folder), and for Git a version range or a rev.
@MainActor
public final class PackageAddSheet: NSObject, NSTextFieldDelegate {
    public enum SourceKind: Int, CaseIterable {
        case git, zip, folder
        var title: String {
            switch self { case .git: return "Git URL"; case .zip: return "ZIP (URL or File)"; case .folder: return "Folder" }
        }
    }

    public let window: NSWindow
    let kindPopup = NSPopUpButton()
    public let locationField = NSTextField()
    let chooseButton = NSButton(title: "Choose…", target: nil, action: nil)
    public let versionField = NSTextField()
    public let revField = NSTextField()
    private let versionLabel = NSTextField(labelWithString: "Version:")
    private let revLabel = NSTextField(labelWithString: "Revision:")
    private let hint = NSTextField(wrappingLabelWithString: "")
    let addButton = NSButton(title: "Add", target: nil, action: nil)
    private var grid: NSGridView!
    private let done: (STAddRequest?) -> Void

    init(done: @escaping (STAddRequest?) -> Void) {
        self.done = done
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 236), styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        let title = NSTextField(labelWithString: "Add a Package")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        for k in SourceKind.allCases { kindPopup.addItem(withTitle: k.title) }
        kindPopup.target = self
        kindPopup.action = #selector(kindChanged(_:))
        for f in [locationField, versionField, revField] {
            f.delegate = self
            f.lineBreakMode = .byTruncatingMiddle
            f.usesSingleLineMode = true
        }
        versionField.placeholderString = "newest tag, e.g. ^1.2.0"
        revField.placeholderString = "tag, branch or commit (optional)"
        chooseButton.bezelStyle = .rounded
        chooseButton.target = self
        chooseButton.action = #selector(choose(_:))
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        let locationRow = NSStackView(views: [locationField, chooseButton])
        locationRow.spacing = 6
        locationField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        grid = NSGridView(views: [
            [NSTextField(labelWithString: "Source:"), kindPopup],
            [NSTextField(labelWithString: "Location:"), locationRow],
            [versionLabel, versionField],
            [revLabel, revField],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.cell(for: kindPopup)?.xPlacement = .leading
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        addButton.bezelStyle = .rounded
        addButton.keyEquivalent = "\r"
        addButton.target = self
        addButton.action = #selector(add(_:))
        let content = NSView(frame: window.contentLayoutRect)
        for v in [title, grid, hint, cancel, addButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 520),
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            versionField.widthAnchor.constraint(equalToConstant: 260),
            revField.widthAnchor.constraint(equalToConstant: 260),
            hint.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 10),
            hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            addButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            addButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            addButton.topAnchor.constraint(greaterThanOrEqualTo: hint.bottomAnchor, constant: 12),
            cancel.trailingAnchor.constraint(equalTo: addButton.leadingAnchor, constant: -8),
            cancel.centerYAnchor.constraint(equalTo: addButton.centerYAnchor),
            addButton.widthAnchor.constraint(greaterThanOrEqualTo: cancel.widthAnchor),
        ])
        window.contentView = content
        window.initialFirstResponder = locationField
        kindChanged(nil)
    }

    public var kind: SourceKind {
        get { SourceKind(rawValue: kindPopup.indexOfSelectedItem) ?? .git }
        set { kindPopup.selectItem(at: newValue.rawValue); kindChanged(nil) }
    }

    @objc func kindChanged(_ sender: Any?) {
        let git = kind == .git
        grid.row(at: 2).isHidden = !git
        grid.row(at: 3).isHidden = !git
        chooseButton.isEnabled = !git
        switch kind {
        case .git:
            locationField.placeholderString = "https://github.com/user/repo.git or file:///path/to/repo"
            hint.stringValue = "The version is chosen among the repository's tags (v1.2.0 or 1.2.0). Leave Version empty for the newest tag, "
                + "allowing later compatible versions (^). Give a revision instead to pin a commit, tag or branch."
        case .zip:
            locationField.placeholderString = "https://example.com/package.zip, or choose a file"
            hint.stringValue = "The archive is unpacked; a single top-level folder (as in GitHub's ZIP downloads) is the package."
        case .folder:
            locationField.placeholderString = "choose a folder"
            hint.stringValue = "The folder is copied into Packages/. Use Update later to copy its changes again."
        }
        validate()
        if let content = window.contentView {
            content.layoutSubtreeIfNeeded()
            window.setContentSize(NSSize(width: 520, height: content.fittingSize.height))
        }
    }

    public func controlTextDidChange(_ obj: Notification) { validate() }

    private func validate() {
        let loc = locationField.stringValue.trimmingCharacters(in: .whitespaces)
        let both = kind == .git && !versionField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
            && !revField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        addButton.isEnabled = !loc.isEmpty && !both
    }

    @objc func choose(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = kind == .folder
        panel.canChooseFiles = kind == .zip
        panel.allowsMultipleSelection = false
        if kind == .zip { panel.allowedContentTypes = [.zip] }
        panel.prompt = "Choose"
        panel.message = kind == .folder ? "Choose the folder of a package (with its stalk.json)" : "Choose a ZIP archive of a package"
        panel.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                self?.locationField.stringValue = url.path
                self?.validate()
            }
        }
    }

    /// The request the fields describe (nil without a location).
    public var request: STAddRequest? {
        let loc = locationField.stringValue.trimmingCharacters(in: .whitespaces)
        guard !loc.isEmpty else { return nil }
        func opt(_ f: NSTextField) -> String? {
            let s = f.stringValue.trimmingCharacters(in: .whitespaces)
            return kind == .git && !s.isEmpty ? s : nil
        }
        return STAddRequest(location: loc, version: opt(versionField), rev: opt(revField))
    }

    @objc func cancel(_ sender: Any?) {
        window.sheetParent?.endSheet(window)
        done(nil)
    }

    @objc func add(_ sender: Any?) {
        guard let r = request else { NSSound.beep(); return }
        window.sheetParent?.endSheet(window)
        done(r)
    }

    /// Sets the location as Choose… does (selftests).
    public func setLocation(_ path: String) {
        locationField.stringValue = path
        validate()
    }

    /// Whether Add can be clicked (selftests).
    public var canAdd: Bool { addButton.isEnabled }

    /// Clicks Add (selftests).
    public func clickAdd() { add(nil) }
}

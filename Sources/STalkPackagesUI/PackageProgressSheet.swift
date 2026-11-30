import AppKit

/// Sheet shown while a package change is resolved and fetched: what is happening, and Cancel.
@MainActor
public final class PackageProgressSheet: NSObject {
    public let window: NSWindow
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "Starting…")
    private let bar = NSProgressIndicator()
    private let cancelButton: NSButton
    private let onCancel: () -> Void

    public var detail: String {
        get { detailLabel.stringValue }
        set { detailLabel.stringValue = newValue }
    }
    public var title: String { titleLabel.stringValue }

    init(title: String, onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 128), styleMask: [.titled], backing: .buffered, defer: false)
        cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
        super.init()
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        detailLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingMiddle
        bar.style = .bar
        bar.isIndeterminate = true
        bar.startAnimation(nil)
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancel(_:))
        let content = NSView(frame: window.contentLayoutRect)
        for v in [titleLabel, detailLabel, bar, cancelButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            bar.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            detailLabel.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 6),
            detailLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            detailLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            cancelButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            cancelButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        window.contentView = content
    }

    @objc func cancel(_ sender: Any?) {
        cancelButton.isEnabled = false
        onCancel()
    }

    /// Clicks Cancel (selftests).
    public func clickCancel() { cancel(nil) }
}

import AppKit

/// A tinted one-line (wrapping) message strip with an icon, used above the project editor.
@MainActor
public final class BannerView: NSView {
    private let box = NSBox()
    private let icon = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")
    private let closeButton = NSButton()
    public var onDismiss: (() -> Void)?

    public var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    public init(symbol: String, tint: NSColor = .systemYellow, dismissible: Bool = false) {
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 28))
        box.boxType = .custom
        box.borderWidth = 0
        box.cornerRadius = 0
        box.fillColor = tint.withAlphaComponent(0.16)
        box.titlePosition = .noTitle
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = tint == .systemYellow ? .systemOrange : tint
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .labelColor
        label.isSelectable = true
        closeButton.bezelStyle = .inline
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss")
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(dismiss(_:))
        closeButton.toolTip = "Dismiss"
        closeButton.isHidden = !dismissible
        for v in [box, icon, label, closeButton] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor), box.trailingAnchor.constraint(equalTo: trailingAnchor),
            box.topAnchor.constraint(equalTo: topAnchor), box.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 14), icon.heightAnchor.constraint(equalToConstant: 14),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            closeButton.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc func dismiss(_ sender: Any?) {
        isHidden = true
        onDismiss?()
    }
}

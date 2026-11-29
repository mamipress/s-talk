import AppKit

/// Standalone Transcript window (all Transcript output and callback errors).
@MainActor
public final class TranscriptWindowController: NSWindowController {
    public let output: OutputView

    init(stalk: STalk) {
        let (scroll, out) = OutputView.make()
        output = out
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Transcript"
        window.contentView = scroll
        super.init(window: window)
        for (text, style) in stalk.transcript.history { out.append(text, style: style) }
        stalk.transcript.register(out)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

import AppKit
import STalkCore

/// Kinds of text shown in output panes.
public enum OutputStyle {
    case transcript, error, warning, info
}

/// Fans out Transcript text and callback errors to every registered output pane.
@MainActor
public final class TranscriptCenter {
    private struct Sink { weak var view: OutputView? }
    private var sinks: [Sink] = []
    /// Everything posted so far (bounded), so that panes opened later can show recent history.
    public private(set) var history: [(String, OutputStyle)] = []

    func register(_ v: OutputView) {
        sinks.removeAll { $0.view == nil }
        sinks.append(Sink(view: v))
    }

    public func post(_ text: String, style: OutputStyle) {
        history.append((text, style))
        if history.count > 2000 { history.removeFirst(history.count - 2000) }
        sinks.removeAll { $0.view == nil }
        for s in sinks { s.view?.append(text, style: style) }
    }

    /// Posts an error report (panes make the places of a name collision clickable).
    public func postError(_ e: STError) {
        history.append((e.report + "\n", .error))
        if history.count > 2000 { history.removeFirst(history.count - 2000) }
        sinks.removeAll { $0.view == nil }
        for s in sinks { s.view?.appendError(e) }
    }
}

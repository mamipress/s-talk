import AppKit
import SwiftUI
import SwiftUIX

// MARK: Search bar (SwiftUIX.SearchBar)

final class SearchBarModel: ObservableObject {
    @Published var text = ""
    @Published var placeholder = "Search"
    @Published var bezeled = true
}

struct SearchBarContent: View {
    @ObservedObject var model: SearchBarModel
    let onChange: () -> Void
    let onCommit: () -> Void
    var body: some View {
        SearchBar(model.placeholder, text: Binding(get: { model.text }, set: { model.text = $0; onChange() }), onCommit: onCommit)
            .isBezeled(model.bezeled)
    }
}

/// Search field from SwiftUIX (`SearchBar`). Events: `action` (Return), `changed`.
@objc(STUIXSearchBar)
public final class STUIXSearchBar: STUIXHostView {
    let model = SearchBarModel()
    @objc public dynamic var text: String { get { model.text } set { model.text = newValue } }
    @objc public dynamic var placeholder: String { get { model.placeholder } set { model.placeholder = newValue } }
    @objc public dynamic var bezeled: Bool { get { model.bezeled } set { model.bezeled = newValue } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        host(SearchBarContent(model: model, onChange: { [weak self] in self?.fire("changed") }, onCommit: { [weak self] in self?.fire("action") }))
    }
    public required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: Text view with a placeholder (SwiftUIX.TextView)

final class PlaceholderTextModel: ObservableObject {
    @Published var text = ""
    @Published var placeholder = "Type here…"
    @Published var fontSize: Double = 13
    @Published var editable = true
}

struct PlaceholderTextContent: View {
    @ObservedObject var model: PlaceholderTextModel
    let onChange: () -> Void
    var body: some View {
        TextView(model.placeholder, text: Binding(get: { model.text }, set: { model.text = $0; onChange() }))
            .font(NSFont.systemFont(ofSize: CGFloat(model.fontSize)))
            .editable(model.editable)
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .textBackgroundColor))
    }
}

/// Multi-line text view that shows a placeholder while empty (AppKit's NSTextView has none). Event: `changed`.
@objc(STUIXPlaceholderTextView)
public final class STUIXPlaceholderTextView: STUIXHostView {
    let model = PlaceholderTextModel()
    @objc public dynamic var text: String { get { model.text } set { model.text = newValue } }
    @objc public dynamic var placeholder: String { get { model.placeholder } set { model.placeholder = newValue } }
    @objc public dynamic var fontSize: Double { get { model.fontSize } set { model.fontSize = newValue } }
    @objc public dynamic var editable: Bool { get { model.editable } set { model.editable = newValue } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        host(PlaceholderTextContent(model: model, onChange: { [weak self] in self?.fire("changed") }))
    }
    public required init?(coder: NSCoder) { fatalError("not used") }
    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.borderColor = NSColor.separatorColor.cgColor }
    }
}

// MARK: Activity indicator (SwiftUIX.ActivityIndicator)

final class ActivityModel: ObservableObject {
    @Published var style = "small"
}

struct ActivityContent: View {
    @ObservedObject var model: ActivityModel
    var body: some View {
        let style: ActivityIndicator.Style
        switch model.style {
        case "mini": style = .mini
        case "regular": style = .regular
        case "large": style = .large
        default: style = .small
        }
        return ActivityIndicator().style(style).id(model.style)
    }
}

/// Spinning activity indicator from SwiftUIX in its four sizes.
@objc(STUIXActivityIndicator)
public final class STUIXActivityIndicator: STUIXHostView {
    let model = ActivityModel()
    /// `mini`, `small`, `regular` or `large`.
    @objc public dynamic var style: String { get { model.style } set { model.style = newValue } }
    public override init(frame: NSRect) {
        super.init(frame: frame)
        host(ActivityContent(model: model))
    }
    public required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: Path control (SwiftUIX.PathControl)

final class PathModel: ObservableObject {
    @Published var path: String? = nil
    @Published var placeholder = "No path"
    @Published var popUp = false
}

struct PathContent: View {
    @ObservedObject var model: PathModel
    let onChange: () -> Void
    var body: some View {
        let control = PathControl(model.placeholder, path: Binding(get: { model.path }, set: { model.path = $0; onChange() }))
        if model.popUp {
            control.pathControlStyle(PopUpPathControlStyle())
        } else {
            control.pathControlStyle(StandardPathControlStyle())
        }
    }
}

/// File-system path display from SwiftUIX (`PathControl`); clicking a component selects it. Event: `action`.
@objc(STUIXPathControl)
public final class STUIXPathControl: STUIXHostView {
    let model = PathModel()
    @objc public dynamic var path: String { get { model.path ?? "" } set { model.path = newValue.isEmpty ? nil : newValue } }
    @objc public dynamic var placeholder: String { get { model.placeholder } set { model.placeholder = newValue } }
    @objc public dynamic var popUp: Bool { get { model.popUp } set { model.popUp = newValue } }
    public override init(frame: NSRect) {
        super.init(frame: frame)
        host(PathContent(model: model, onChange: { [weak self] in self?.fire("action") }))
    }
    public required init?(coder: NSCoder) { fatalError("not used") }
}

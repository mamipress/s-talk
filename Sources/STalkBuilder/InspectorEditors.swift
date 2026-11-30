import AppKit
import STalkCore
import STalkUI

/// Target object that runs a closure (keeps editor wiring local).
final class ClosureTarget: NSObject {
    let body: (Any?) -> Void
    init(_ body: @escaping (Any?) -> Void) { self.body = body }
    @objc func fire(_ sender: Any?) { body(sender) }
}

/// Text view delegate that commits when editing ends.
final class TextCommitter: NSObject, NSTextViewDelegate {
    let body: (String) -> Void
    init(_ body: @escaping (String) -> Void) { self.body = body }
    func textDidEndEditing(_ notification: Notification) {
        if let tv = notification.object as? NSTextView { body(tv.string) }
    }
}

/// One editor in the inspector: its view, the controls by name (for selftests) and a refresh from the model.
@MainActor
struct InspectorEditor {
    var view: NSView
    var controls: [String: NSView] = [:]
    var refresh: (JSONValue) -> Void = { _ in }
}

/// Builds editors for property types. `commit` receives the new value (nil = back to the default).
@MainActor
enum EditorFactory {
    static func textField(_ s: String, width: CGFloat? = nil, retain: inout [AnyObject], commit: @escaping (String) -> Void) -> NSTextField {
        let f = NSTextField(string: s)
        f.controlSize = .small
        f.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        f.cell?.sendsActionOnEndEditing = true
        f.lineBreakMode = .byTruncatingTail
        let t = ClosureTarget { s in if let tf = s as? NSTextField { commit(tf.stringValue) } }
        retain.append(t)
        f.target = t
        f.action = #selector(ClosureTarget.fire(_:))
        if let w = width { f.widthAnchor.constraint(equalToConstant: w).isActive = true }
        return f
    }

    static func checkbox(_ title: String, _ on: Bool, retain: inout [AnyObject], commit: @escaping (Bool) -> Void) -> NSButton {
        let t = ClosureTarget { s in if let b = s as? NSButton { commit(b.state == .on) } }
        retain.append(t)
        let b = NSButton(checkboxWithTitle: title, target: t, action: #selector(ClosureTarget.fire(_:)))
        b.controlSize = .small
        b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        b.state = on ? .on : .off
        return b
    }

    static func popup(_ items: [String], _ selected: String, retain: inout [AnyObject], commit: @escaping (String) -> Void) -> NSPopUpButton {
        let p = NSPopUpButton(frame: .zero, pullsDown: false)
        p.controlSize = .small
        p.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        p.addItems(withTitles: items)
        p.selectItem(withTitle: selected)
        let t = ClosureTarget { s in if let p = s as? NSPopUpButton, let title = p.titleOfSelectedItem { commit(title) } }
        retain.append(t)
        p.target = t
        p.action = #selector(ClosureTarget.fire(_:))
        return p
    }

    static func row(_ views: [NSView], spacing: CGFloat = 4) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = spacing
        s.alignment = .centerY
        return s
    }

    static func number(_ v: Double) -> String { JSONWriter.number(v) }

    /// The editor for a property type.
    static func editor(for p: STUIProperty, value: JSONValue, retain: inout [AnyObject], commit: @escaping (JSONValue?) -> Void) -> InspectorEditor {
        switch p.type {
        case .string, .symbol:
            let f = textField(value.string ?? "", retain: &retain) { commit(.string($0)) }
            if case .symbol = p.type { f.placeholderString = "SF Symbol name" }
            return InspectorEditor(view: f, controls: [p.name: f], refresh: { f.stringValue = $0.string ?? "" })
        case .text:
            let f = textField(value.string ?? "", retain: &retain) { commit(.string($0)) }
            f.usesSingleLineMode = false
            f.cell?.wraps = true
            f.cell?.isScrollable = false
            f.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
            f.toolTip = "⌥↩ inserts a line break"
            return InspectorEditor(view: f, controls: [p.name: f], refresh: { f.stringValue = $0.string ?? "" })
        case .number(let lo, let hi, let step, let integer):
            var stepperRef: NSStepper?
            let f = textField(number(value.number ?? 0), width: 70, retain: &retain) { s in
                guard let d = Double(s.trimmingCharacters(in: .whitespaces)) else { NSSound.beep(); return }
                commit(.number(min(max(integer ? d.rounded() : d, lo), hi)))
            }
            let st = NSStepper()
            st.controlSize = .small
            st.minValue = lo; st.maxValue = hi; st.increment = step
            st.doubleValue = value.number ?? 0
            st.valueWraps = false
            let t = ClosureTarget { s in
                guard let st = s as? NSStepper else { return }
                f.stringValue = number(st.doubleValue)
                commit(.number(st.doubleValue))
            }
            retain.append(t)
            st.target = t
            st.action = #selector(ClosureTarget.fire(_:))
            stepperRef = st
            return InspectorEditor(view: row([f, st, NSView()]), controls: [p.name: f, p.name + ".stepper": st], refresh: { v in
                f.stringValue = number(v.number ?? 0); stepperRef?.doubleValue = v.number ?? 0
            })
        case .bool:
            let b = checkbox("", value.bool ?? false, retain: &retain) { commit(.bool($0)) }
            return InspectorEditor(view: b, controls: [p.name: b], refresh: { b.state = $0.bool == true ? .on : .off })
        case .choice(let options):
            let pop = popup(options, value.string ?? options.first ?? "", retain: &retain) { commit(.string($0)) }
            return InspectorEditor(view: pop, controls: [p.name: pop], refresh: { pop.selectItem(withTitle: $0.string ?? "") })
        case .color:
            let well = NSColorWell(style: .minimal)
            well.color = value.string.flatMap { STUIColor.parse($0) } ?? .clear
            well.widthAnchor.constraint(equalToConstant: 38).isActive = true
            well.heightAnchor.constraint(equalToConstant: 20).isActive = true
            let f = textField(value.string ?? "", retain: &retain) { s in
                let t = s.trimmingCharacters(in: .whitespaces)
                if t.isEmpty { commit(nil); return }
                guard STUIColor.parse(t) != nil else { NSSound.beep(); return }
                commit(.string(t))
            }
            f.placeholderString = "default"
            f.toolTip = "#RRGGBB, #RRGGBBAA or a semantic name: " + STUIColor.semanticNames.prefix(6).joined(separator: ", ") + " …"
            let t = ClosureTarget { s in
                guard let w = s as? NSColorWell else { return }
                let hex = STUIColor.hex(w.color)
                f.stringValue = hex
                commit(.string(hex))
            }
            retain.append(t)
            well.target = t
            well.action = #selector(ClosureTarget.fire(_:))
            return InspectorEditor(view: row([well, f]), controls: [p.name: f, p.name + ".well": well], refresh: { v in
                f.stringValue = v.string ?? ""; well.color = v.string.flatMap { STUIColor.parse($0) } ?? .clear
            })
        case .font:
            let cur = STUIFont.normalized(value)
            var size = cur["size"]?.number ?? 13
            var weight = cur["weight"]?.string ?? "regular"
            var mono = cur["monospaced"]?.bool ?? false
            func send() {
                var o: [String: JSONValue] = ["size": .number(size), "weight": .string(weight)]
                if mono { o["monospaced"] = .bool(true) }
                commit(.object(o))
            }
            let st = NSStepper()
            let f = textField(number(size), width: 40, retain: &retain) { s in
                guard let d = Double(s), d >= 1, d <= 512 else { NSSound.beep(); return }
                size = d; st.doubleValue = d; send()
            }
            st.controlSize = .small
            st.minValue = 1; st.maxValue = 512; st.doubleValue = size
            let tst = ClosureTarget { _ in size = st.doubleValue; f.stringValue = number(size); send() }
            retain.append(tst)
            st.target = tst
            st.action = #selector(ClosureTarget.fire(_:))
            let pop = popup(STUIFont.weights, weight, retain: &retain) { weight = $0; send() }
            let m = checkbox("Mono", mono, retain: &retain) { mono = $0; send() }
            return InspectorEditor(view: row([f, st, pop, m]), controls: [p.name + ".size": f, p.name + ".stepper": st, p.name + ".weight": pop, p.name + ".mono": m],
                                   refresh: { v in
                let n = STUIFont.normalized(v)
                size = n["size"]?.number ?? 13; weight = n["weight"]?.string ?? "regular"; mono = n["monospaced"]?.bool ?? false
                f.stringValue = number(size); st.doubleValue = size; pop.selectItem(withTitle: weight); m.state = mono ? .on : .off
            })
        case .stringList:
            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 160, height: 60))
            tv.isRichText = false
            tv.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            tv.string = (value.strings ?? []).joined(separator: "\n")
            tv.autoresizingMask = [.width]
            tv.isVerticallyResizable = true
            tv.textContainer?.widthTracksTextView = true
            scroll.documentView = tv
            scroll.heightAnchor.constraint(equalToConstant: 64).isActive = true
            let c = TextCommitter { s in commit(.strings(s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty })) }
            retain.append(c)
            tv.delegate = c
            tv.toolTip = "One item per line"
            return InspectorEditor(view: scroll, controls: [p.name: tv], refresh: { tv.string = ($0.strings ?? []).joined(separator: "\n") })
        case .size:
            let n = value.numbers ?? [0, 0]
            var w = n.first ?? 0, h = n.count > 1 ? n[1] : 0
            let fw = textField(number(w), width: 56, retain: &retain) { s in guard let d = Double(s), d >= 0 else { NSSound.beep(); return }; w = d; commit(.numbers([w, h])) }
            let fh = textField(number(h), width: 56, retain: &retain) { s in guard let d = Double(s), d >= 0 else { NSSound.beep(); return }; h = d; commit(.numbers([w, h])) }
            return InspectorEditor(view: row([fw, NSTextField(labelWithString: "×"), fh, NSView()]), controls: [p.name + ".width": fw, p.name + ".height": fh],
                                   refresh: { v in let n = v.numbers ?? [0, 0]; w = n.first ?? 0; h = n.count > 1 ? n[1] : 0; fw.stringValue = number(w); fh.stringValue = number(h) })
        case .insets:
            let f = textField((value.numbers ?? [0, 0, 0, 0]).map { number($0) }.joined(separator: " "), retain: &retain) { s in
                let n = s.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
                guard n.count == 4 else { NSSound.beep(); return }
                commit(.numbers(n))
            }
            f.placeholderString = "top left bottom right"
            return InspectorEditor(view: f, controls: [p.name: f], refresh: { f.stringValue = ($0.numbers ?? [0, 0, 0, 0]).map { number($0) }.joined(separator: " ") })
        }
    }
}

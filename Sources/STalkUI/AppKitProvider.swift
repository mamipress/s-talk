import AppKit
import STalkCore

/// The built-in components (AppKit controls). Kind names are platform-neutral.
public struct AppKitProvider: STUIProvider {
    public static let providerName = "AppKit"
    public static let categoryOrder = ["Containers", "Text", "Buttons", "Values", "Data", "Media", "Custom"]
    public var name: String { AppKitProvider.providerName }
    public init() {}

    @MainActor public func components() -> [STUIComponent] {
        containers() + textComponents() + buttons() + values() + dataAndMedia()
    }

    @MainActor func make(_ kind: String, _ display: String? = nil, _ category: String, _ symbol: String, _ w: CGFloat, _ h: CGFloat,
                         _ f: @escaping ([String: JSONValue], STUIApplyContext) -> NSView) -> STUIComponent {
        STUIComponent(kind: kind, displayName: display, category: category, provider: name, symbol: symbol,
                      defaultSize: CGSize(width: w, height: h), make: f)
    }

    // MARK: containers

    @MainActor func containers() -> [STUIComponent] {
        let window = make("Window", nil, "Containers", "macwindow", 480, 320) { _, _ in STUIRootView(frame: NSRect(x: 0, y: 0, width: 480, height: 320)) }
        window.container = .views
        window.hiddenFromPalette = true
        window.properties = [
            P.string("title", "Title", "Window", P.on { (r: STUIRootView, s: String) in r.title = s }),
            P.size("size", "Size", CGSize(width: 480, height: 320), P.on { (r: STUIRootView, s: CGSize) in r.designSize = s }),
            P.bool("resizable", "Resizable", true, P.on { (r: STUIRootView, b: Bool) in r.resizable = b }),
            P.size("minSize", "Minimum Size", .zero, P.on { (r: STUIRootView, s: CGSize) in r.minContentSize = s }),
        ]
        window.events = [STUIEvent.notification("closed", "Closed", NSWindow.willCloseNotification, object: { $0.window })]
        window.primaryObject = { $0.window ?? $0 }

        let view = make("View", nil, "Containers", "square.dashed", 200, 120) { _, _ in STUIContainerView() }
        view.container = .views
        view.properties = [P.color("backgroundColor", "Background", P.on { (v: STUIContainerView, c: NSColor?) in v.backgroundColor = c })]

        let box = make("Box", nil, "Containers", "square.on.square", 220, 140) { _, _ in
            let b = NSBox()
            b.title = "Box"
            return b
        }
        box.container = .views
        box.contentView = { ($0 as? NSBox)?.contentView ?? $0 }
        box.properties = [
            P.string("title", "Title", "Box", P.on { (b: NSBox, s: String) in b.title = s }),
            P.bool("titleVisible", "Show Title", true, P.on { (b: NSBox, x: Bool) in b.titlePosition = x ? .atTop : .noTitle }),
        ]

        let stack = make("StackView", "Stack View", "Containers", "square.stack.3d.up", 200, 120) { _, _ in
            let s = STUIStackView()
            s.orientation = .vertical
            s.spacing = 8
            s.distribution = .gravityAreas
            return s
        }
        stack.container = .stack
        stack.properties = [
            P.choice("orientation", "Orientation", ["vertical", "horizontal"], "vertical", P.on { (s: STUIStackView, x: String) in
                s.orientation = x == "horizontal" ? .horizontal : .vertical }),
            P.number("spacing", "Spacing", 8, min: 0, max: 200, integer: true, P.on { (s: NSStackView, x: Double) in s.spacing = x }),
            P.choice("alignment", "Alignment", ["leading", "center", "trailing"], "leading", P.on { (s: STUIStackView, x: String) in s.alignmentName = x }),
            P.choice("distribution", "Distribution", ["gravity", "fill", "fillEqually", "fillProportionally", "equalSpacing", "equalCentering"], "gravity",
                     P.on { (s: STUIStackView, x: String) in s.distributionName = x }),
            P.insets("insets", "Insets (t l b r)", P.on { (s: NSStackView, x: NSEdgeInsets) in s.edgeInsets = x }),
        ]

        let tabs = make("TabView", "Tab View", "Containers", "rectangle.topthird.inset.filled", 360, 240) { _, _ in NSTabView() }
        tabs.container = .tabs
        tabs.childKinds = ["Tab"]
        tabs.initialChildren = {
            [STUINode(kind: "Tab", id: "tab", props: ["title": .string("Tab 1")]), STUINode(kind: "Tab", id: "tab", props: ["title": .string("Tab 2")])]
        }

        let tab = make("Tab", nil, "Containers", "rectangle.topthird.inset.filled", 360, 200) { _, _ in STUITabContentView() }
        tab.container = .views
        tab.hiddenFromPalette = true
        tab.canBeOutlet = false
        tab.properties = [P.string("title", "Title", "Tab", P.on { (t: STUITabContentView, s: String) in t.title = s })]

        let scroll = make("ScrollView", "Scroll View", "Containers", "scroll", 240, 160) { _, _ in
            let sv = NSScrollView()
            sv.documentView = STUIScrollDocumentView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
            sv.hasVerticalScroller = true
            sv.borderType = .bezelBorder
            return sv
        }
        scroll.container = .views
        scroll.contentView = { ($0 as? NSScrollView)?.documentView ?? $0 }
        scroll.properties = [
            P.size("contentSize", "Content Size", CGSize(width: 400, height: 600), P.on { (s: NSScrollView, x: CGSize) in s.documentView?.setFrameSize(x) }),
            P.choice("border", "Border", ["bezel", "line", "none"], "bezel", P.on { (s: NSScrollView, x: String) in
                s.borderType = x == "line" ? .lineBorder : x == "none" ? .noBorder : .bezelBorder }),
            P.bool("verticalScroller", "Vertical Scroller", true, P.on { (s: NSScrollView, x: Bool) in s.hasVerticalScroller = x }),
            P.bool("horizontalScroller", "Horizontal Scroller", false, P.on { (s: NSScrollView, x: Bool) in s.hasHorizontalScroller = x }),
        ]
        return [window, view, box, stack, tabs, tab, scroll]
    }

    // MARK: text

    @MainActor func textComponents() -> [STUIComponent] {
        let label = make("Label", nil, "Text", "textformat", 100, 16) { _, _ in NSTextField(labelWithString: "Label") }
        label.properties = [
            P.text("text", "Text", "Label", P.on { (t: NSTextField, s: String) in t.stringValue = s }),
            P.controlFont,
            P.color("textColor", "Color", P.on { (t: NSTextField, c: NSColor?) in t.textColor = c ?? .labelColor }),
            P.alignment,
            P.bool("wraps", "Wraps", false, P.on { (t: NSTextField, b: Bool) in
                t.cell?.wraps = b
                t.lineBreakMode = b ? .byWordWrapping : .byClipping
                t.maximumNumberOfLines = b ? 0 : 1
            }),
            P.bool("selectable", "Selectable", false, P.on { (t: NSTextField, b: Bool) in t.isSelectable = b }),
        ]

        func field(_ kind: String, _ display: String, _ symbol: String, _ w: CGFloat, _ h: CGFloat, placeholder: String,
                   _ f: @escaping () -> NSTextField) -> STUIComponent {
            let c = make(kind, display, "Text", symbol, w, h) { _, _ in f() }
            c.properties = [
                P.text("text", "Text", "", P.on { (t: NSTextField, s: String) in t.stringValue = s }),
                P.string("placeholder", "Placeholder", placeholder, P.on { (t: NSTextField, s: String) in t.placeholderString = s.isEmpty ? nil : s }),
                P.controlFont, P.alignment, P.enabled,
            ]
            c.action = STUIEvent.controlAction("Action (Return)")
            c.events = [STUIEvent.notification("changed", "Changed", NSControl.textDidChangeNotification)]
            return c
        }
        let text = field("TextField", "Text Field", "character.cursor.ibeam", 160, 21, placeholder: "") { NSTextField(string: "") }
        text.properties.append(P.bool("editable", "Editable", true, P.on { (t: NSTextField, b: Bool) in t.isEditable = b }))
        let secure = field("SecureTextField", "Secure Text Field", "lock.rectangle", 160, 21, placeholder: "") { NSSecureTextField(string: "") }
        let search = field("SearchField", "Search Field", "magnifyingglass", 160, 22, placeholder: "Search") {
            let s = NSSearchField(string: "")
            s.placeholderString = "Search"
            return s
        }

        let combo = make("ComboBox", "Combo Box", "Text", "filemenu.and.selection", 160, 26) { _, _ in NSComboBox() }
        combo.properties = [
            P.list("items", "Items", ["Item 1", "Item 2", "Item 3"], P.on { (c: NSComboBox, s: [String]) in c.removeAllItems(); c.addItems(withObjectValues: s) }),
            P.text("text", "Text", "", P.on { (c: NSComboBox, s: String) in c.stringValue = s }),
            P.bool("completes", "Completes", false, P.on { (c: NSComboBox, b: Bool) in c.completes = b }),
            P.controlFont, P.enabled,
        ]
        combo.action = STUIEvent.controlAction()
        combo.events = [STUIEvent.notification("changed", "Changed", NSControl.textDidChangeNotification)]

        let tv = make("TextView", "Text View", "Text", "text.alignleft", 240, 120) { _, _ in
            let sv = NSScrollView()
            let t = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
            t.isRichText = false
            t.font = .systemFont(ofSize: 13)
            t.autoresizingMask = [.width]
            t.isVerticallyResizable = true
            t.textContainer?.widthTracksTextView = true
            sv.documentView = t
            sv.hasVerticalScroller = true
            sv.borderType = .bezelBorder
            return sv
        }
        func textView(_ v: NSView) -> NSTextView? { (v as? NSScrollView)?.documentView as? NSTextView }
        tv.primaryObject = { textView($0) ?? $0 }
        tv.properties = [
            P.text("text", "Text", "", { v, s in textView(v)?.string = s }),
            P.font { v, f in textView(v)?.font = f },
            P.color("textColor", "Color", { v, c in textView(v)?.textColor = c ?? .textColor }),
            P.bool("editable", "Editable", true, { v, b in textView(v)?.isEditable = b }),
        ]
        tv.events = [STUIEvent.notification("changed", "Changed", NSText.didChangeNotification, object: { textView($0) })]
        return [label, text, secure, search, combo, tv]
    }

    // MARK: buttons

    @MainActor func buttons() -> [STUIComponent] {
        let button = make("Button", nil, "Buttons", "button.horizontal", 96, 32) { _, _ in
            NSButton(title: "Button", target: nil, action: nil)
        }
        let styles: [String: NSButton.BezelStyle] = ["push": .push, "flexible": .flexiblePush, "square": .smallSquare, "inline": .inline,
                                                     "recessed": .recessed, "help": .helpButton, "circular": .circular]
        button.properties = [
            P.string("title", "Title", "Button", P.on { (b: NSButton, s: String) in b.title = s }),
            P.choice("style", "Style", ["push", "flexible", "square", "inline", "recessed", "circular", "help"], "push",
                     P.on { (b: NSButton, s: String) in b.bezelStyle = styles[s] ?? .push }),
            P.symbol("symbol", "SF Symbol", "", P.on { (b: NSButton, s: String) in
                b.image = s.isEmpty ? nil : NSImage(systemSymbolName: s, accessibilityDescription: nil)
                b.imagePosition = s.isEmpty ? .noImage : .imageLeading
            }),
            P.choice("key", "Key Equivalent", ["none", "return", "escape"], "none", P.on { (b: NSButton, s: String) in
                b.keyEquivalent = s == "return" ? "\r" : s == "escape" ? "\u{1b}" : "" }),
            P.controlFont, P.enabled,
        ]
        button.action = STUIEvent.controlAction()

        func toggle(_ kind: String, _ display: String, _ symbol: String, _ title: String, _ f: @escaping () -> NSButton) -> STUIComponent {
            let c = make(kind, display, "Buttons", symbol, 120, 18) { _, _ in f() }
            c.properties = [
                P.string("title", "Title", title, P.on { (b: NSButton, s: String) in b.title = s }),
                P.bool("checked", "Checked", false, P.on { (b: NSButton, x: Bool) in b.state = x ? .on : .off }),
                P.controlFont, P.enabled,
            ]
            c.action = STUIEvent.controlAction()
            return c
        }
        let check = toggle("Checkbox", "Checkbox", "checkmark.square", "Checkbox") { NSButton(checkboxWithTitle: "Checkbox", target: nil, action: nil) }
        let radio = toggle("RadioButton", "Radio Button", "circle.inset.filled", "Option") { NSButton(radioButtonWithTitle: "Option", target: nil, action: nil) }

        let sw = make("Switch", nil, "Buttons", "switch.2", 40, 24) { _, _ in NSSwitch() }
        sw.properties = [P.bool("on", "On", false, P.on { (s: NSSwitch, b: Bool) in s.state = b ? .on : .off }), P.enabled]
        sw.action = STUIEvent.controlAction()

        let popup = make("PopUpButton", "Pop-Up Button", "Buttons", "filemenu.and.cursorarrow", 140, 25) { _, _ in
            let p = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 140, height: 25), pullsDown: false)
            p.addItems(withTitles: ["Item 1", "Item 2", "Item 3"])
            return p
        }
        popup.properties = [
            P.list("items", "Items", ["Item 1", "Item 2", "Item 3"], P.on { (p: NSPopUpButton, s: [String]) in
                let sel = p.indexOfSelectedItem
                p.removeAllItems(); p.addItems(withTitles: s)
                if sel >= 0, sel < s.count { p.selectItem(at: sel) }
            }),
            P.number("selectedIndex", "Selected Index", 0, min: 0, max: 999, integer: true, P.on { (p: NSPopUpButton, n: Double) in
                if Int(n) < p.numberOfItems { p.selectItem(at: Int(n)) } }),
            P.controlFont, P.enabled,
        ]
        popup.action = STUIEvent.controlAction()

        let seg = make("SegmentedControl", "Segmented Control", "Buttons", "rectangle.split.3x1", 180, 24) { _, _ in
            NSSegmentedControl(labels: ["One", "Two", "Three"], trackingMode: .selectOne, target: nil, action: nil)
        }
        seg.properties = [
            P.list("segments", "Segments", ["One", "Two", "Three"], P.on { (s: NSSegmentedControl, l: [String]) in
                s.segmentCount = l.count
                for (i, t) in l.enumerated() { s.setLabel(t, forSegment: i); s.setWidth(0, forSegment: i) }
            }),
            P.number("selectedIndex", "Selected Index", 0, min: -1, max: 999, integer: true, P.on { (s: NSSegmentedControl, n: Double) in
                s.selectedSegment = Int(n) < s.segmentCount ? Int(n) : -1 }),
            P.choice("mode", "Tracking", ["selectOne", "selectAny", "momentary"], "selectOne", P.on { (s: NSSegmentedControl, m: String) in
                s.trackingMode = m == "selectAny" ? .selectAny : m == "momentary" ? .momentary : .selectOne }),
            P.enabled,
        ]
        seg.action = STUIEvent.controlAction()

        let well = make("ColorWell", "Color Well", "Buttons", "paintpalette", 44, 24) { _, _ in NSColorWell() }
        well.properties = [
            P.color("color", "Color", default: "systemBlueColor", P.on { (w: NSColorWell, c: NSColor?) in w.color = c ?? .systemBlue }),
            P.choice("style", "Style", ["default", "minimal", "expanded"], "default", P.on { (w: NSColorWell, s: String) in
                w.colorWellStyle = s == "minimal" ? .minimal : s == "expanded" ? .expanded : .default }),
            P.enabled,
        ]
        well.action = STUIEvent.controlAction()
        return [button, check, radio, sw, popup, seg, well]
    }

    // MARK: values

    @MainActor func values() -> [STUIComponent] {
        func range(_ c: STUIComponent, value: Double, max: Double) {
            c.properties += [
                P.number("minValue", "Minimum", 0, P.on { (x: NSObject, n: Double) in x.setValue(n, forKey: "minValue") }),
                P.number("maxValue", "Maximum", max, P.on { (x: NSObject, n: Double) in x.setValue(n, forKey: "maxValue") }),
                P.number("value", "Value", value, P.on { (x: NSObject, n: Double) in x.setValue(n, forKey: x is NSProgressIndicator ? "doubleValue" : "doubleValue") }),
            ]
        }
        let slider = make("Slider", nil, "Values", "slider.horizontal.3", 160, 24) { _, _ in NSSlider(value: 50, minValue: 0, maxValue: 100, target: nil, action: nil) }
        range(slider, value: 50, max: 100)
        slider.properties += [
            P.number("tickMarks", "Tick Marks", 0, min: 0, max: 100, integer: true, P.on { (s: NSSlider, n: Double) in s.numberOfTickMarks = Int(n) }),
            P.bool("continuous", "Continuous", true, P.on { (s: NSSlider, b: Bool) in s.isContinuous = b }),
            P.enabled,
        ]
        slider.action = STUIEvent.controlAction()

        let stepper = make("Stepper", nil, "Values", "plusminus", 19, 28) { _, _ in
            let s = NSStepper()
            s.minValue = 0; s.maxValue = 100
            return s
        }
        range(stepper, value: 0, max: 100)
        stepper.properties += [P.number("increment", "Increment", 1, min: 0, P.on { (s: NSStepper, n: Double) in s.increment = n }), P.enabled]
        stepper.action = STUIEvent.controlAction()

        let bar = make("ProgressBar", "Progress Bar", "Values", "chart.bar.fill", 160, 20) { _, _ in
            let p = NSProgressIndicator()
            p.style = .bar
            p.isIndeterminate = false
            p.minValue = 0; p.maxValue = 100; p.doubleValue = 30
            return p
        }
        range(bar, value: 30, max: 100)
        bar.properties.append(STUIProperty("indeterminate", "Indeterminate", .bool, .bool(false), apply: { v, x, ctx in
            guard let p = v as? NSProgressIndicator, let b = x.bool else { return }
            p.isIndeterminate = b
            if b && !ctx.design { p.startAnimation(nil) } else { p.stopAnimation(nil) }
        }))

        let spinner = make("Spinner", nil, "Values", "rays", 32, 32) { _, _ in
            let p = NSProgressIndicator()
            p.style = .spinning
            p.isIndeterminate = true
            p.isDisplayedWhenStopped = true
            return p
        }
        spinner.properties = [
            P.choice("size", "Size", ["regular", "small", "mini", "large"], "regular", P.on { (p: NSProgressIndicator, s: String) in
                p.controlSize = s == "small" ? .small : s == "mini" ? .mini : s == "large" ? .large : .regular }),
            STUIProperty("animating", "Animating", .bool, .bool(true), apply: { v, x, ctx in
                guard let p = v as? NSProgressIndicator, let b = x.bool else { return }
                if b && !ctx.design { p.startAnimation(nil) } else { p.stopAnimation(nil) }
            }),
        ]

        let level = make("LevelIndicator", "Level Indicator", "Values", "gauge.with.dots.needle.33percent", 120, 18) { _, _ in
            let l = NSLevelIndicator()
            l.minValue = 0; l.maxValue = 5; l.doubleValue = 3
            l.levelIndicatorStyle = .continuousCapacity
            return l
        }
        range(level, value: 3, max: 5)
        level.properties += [
            P.choice("style", "Style", ["continuous", "discrete", "relevancy", "rating"], "continuous", P.on { (l: NSLevelIndicator, s: String) in
                l.levelIndicatorStyle = s == "discrete" ? .discreteCapacity : s == "relevancy" ? .relevancy : s == "rating" ? .rating : .continuousCapacity }),
            P.bool("editable", "Editable", false, P.on { (l: NSLevelIndicator, b: Bool) in l.isEditable = b }),
        ]
        level.action = STUIEvent.controlAction()

        let date = make("DatePicker", "Date Picker", "Values", "calendar", 140, 28) { _, _ in
            let d = NSDatePicker()
            d.datePickerStyle = .textFieldAndStepper
            d.datePickerElements = .yearMonthDay
            d.dateValue = Date()
            return d
        }
        date.properties = [
            P.choice("style", "Style", ["textFieldAndStepper", "clockAndCalendar", "textField"], "textFieldAndStepper", P.on { (d: NSDatePicker, s: String) in
                d.datePickerStyle = s == "clockAndCalendar" ? .clockAndCalendar : s == "textField" ? .textField : .textFieldAndStepper }),
            P.choice("elements", "Elements", ["date", "dateTime", "time"], "date", P.on { (d: NSDatePicker, s: String) in
                d.datePickerElements = s == "time" ? .hourMinuteSecond : s == "dateTime" ? [.yearMonthDay, .hourMinute] : .yearMonthDay }),
            P.enabled,
        ]
        date.action = STUIEvent.controlAction()
        return [slider, stepper, bar, spinner, level, date]
    }

    // MARK: data, media, custom

    @MainActor func dataAndMedia() -> [STUIComponent] {
        let table = make("TableView", "Table View", "Data", "tablecells", 300, 160) { _, _ in
            let sv = NSScrollView()
            let t = NSTableView()
            t.usesAlternatingRowBackgroundColors = true
            t.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            sv.documentView = t
            sv.hasVerticalScroller = true
            sv.borderType = .bezelBorder
            return sv
        }
        func tableOf(_ v: NSView) -> NSTableView? { (v as? NSScrollView)?.documentView as? NSTableView }
        table.primaryObject = { tableOf($0) ?? $0 }
        table.properties = [
            P.list("columns", "Columns", ["Name", "Value"], { v, cols in
                guard let t = tableOf(v) else { return }
                for c in t.tableColumns { t.removeTableColumn(c) }
                for name in cols {
                    let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
                    c.title = name
                    c.width = max(40, (v.frame.width - 20) / CGFloat(max(cols.count, 1)))
                    t.addTableColumn(c)
                }
            }),
            P.bool("headers", "Show Headers", true, { v, b in tableOf(v)?.headerView = b ? NSTableHeaderView() : nil }),
            P.bool("alternatingRows", "Alternating Rows", true, { v, b in tableOf(v)?.usesAlternatingRowBackgroundColors = b }),
            P.bool("multipleSelection", "Multiple Selection", false, { v, b in tableOf(v)?.allowsMultipleSelection = b }),
        ]
        table.events = [
            STUIEvent.notification("selectionChanged", "Selection Changed", NSTableView.selectionDidChangeNotification, object: { tableOf($0) }),
            STUIEvent("doubleClick", "Double Click") { v, sink in
                guard let t = tableOf(v) else { return }
                t.target = sink
                t.doubleAction = #selector(STUIEventSink.fire(_:))
            },
        ]
        table.connectOwner = { v, owner in
            guard let t = tableOf(v) else { return }
            // Through ObjC setters: the owner (often a Smalltalk class) need not be declared to conform in Swift.
            t.perform(NSSelectorFromString("setDataSource:"), with: owner)
            t.perform(NSSelectorFromString("setDelegate:"), with: owner)
            t.reloadData()
        }

        let image = make("ImageView", "Image View", "Media", "photo", 64, 64) { _, ctx in
            let iv = STUIImageView()
            iv.baseDirectory = ctx.baseDirectory
            iv.imageScaling = .scaleProportionallyUpOrDown
            iv.symbolName = "photo"
            return iv
        }
        image.properties = [
            P.symbol("symbol", "SF Symbol", "photo", P.on { (i: STUIImageView, s: String) in i.symbolName = s }),
            P.string("file", "Image File", "", P.on { (i: STUIImageView, s: String) in i.fileName = s }),
            P.choice("scaling", "Scaling", ["proportionallyUpOrDown", "proportionallyDown", "axesIndependently", "none"], "proportionallyUpOrDown",
                     P.on { (i: NSImageView, s: String) in
                         i.imageScaling = s == "proportionallyDown" ? .scaleProportionallyDown : s == "axesIndependently" ? .scaleAxesIndependently
                             : s == "none" ? .scaleNone : .scaleProportionallyUpOrDown }),
            P.color("tint", "Tint", P.on { (i: NSImageView, c: NSColor?) in i.contentTintColor = c }),
        ]

        let sep = make("Separator", nil, "Media", "minus", 160, 5) { _, _ in
            let b = NSBox()
            b.boxType = .separator
            return b
        }
        sep.canBeOutlet = false

        let custom = make("CustomView", "Custom View", "Custom", "puzzlepiece.extension", 120, 80) { props, _ in
            let name = props["className"]?.string ?? "NSView"
            guard let cls = NSClassFromString(name) else { return STUIPlaceholderView(message: "missing class \(name)") }
            guard let viewClass = cls as? NSView.Type else { return STUIPlaceholderView(message: "\(name) is not an NSView subclass") }
            return viewClass.init(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
        }
        var className = P.string("className", "Class", "NSView", { _, _ in })
        className.identity = true
        className.atCreation = true
        custom.properties = [className]
        return [table, image, sep, custom]
    }
}

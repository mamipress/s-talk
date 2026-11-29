import AppKit
import STalkCore
import STalkKit
import STalkUI

/// Inspector: editing values (written through setters after a type check) and live update (visible rows follow
/// the objects). Edits go through the real cell: the field editor of the Value cell gets the text and the
/// Return / Esc commands; refreshes are called directly and also come from the real timer.
@MainActor
extension SelfTests {
    static var inspectorLive: [STSelfTest.Scenario] {
        [
            .init("inspector-live-gallery", inspectorLiveGallery),
            .init("inspector-live-types", inspectorLiveTypes),
            .init("inspector-live-smalltalk", inspectorLiveSmalltalk),
            .init("inspector-live-follow", inspectorLiveFollow),
            .init("inspector-live-timer", inspectorLiveTimer),
            .init("inspector-live-awkward", inspectorLiveAwkward),
        ]
    }

    // MARK: helpers

    /// Expands the rows along a path of names from the root and scrolls the last one into view.
    static func liveRow(_ t: STSelfTest, _ ic: InspectorWindowController, _ path: [String]) -> InspectorNode? {
        var n = ic.root
        for name in path {
            ic.expand(n)
            guard let c = n.child(named: name) else { t.fail("no row '\(name)' under '\(n.name)' (have: \(n.children.prefix(12).map { $0.name }))"); return nil }
            n = c
        }
        liveShow(ic, n)
        return n
    }

    static func liveShow(_ ic: InspectorWindowController, _ n: InspectorNode) {
        let row = ic.outline.row(forItem: n)
        if row >= 0 { ic.outline.scrollRowToVisible(row) }
        ic.window?.displayIfNeeded()
    }

    /// Edits a row as a user does: start editing the Value cell, put the text in the field editor, then Return
    /// (commit) or Esc. False if the row did not start editing.
    @discardableResult
    static func liveType(_ t: STSelfTest, _ ic: InspectorWindowController, _ n: InspectorNode, _ text: String, commit: Bool = true) -> Bool {
        guard ic.beginEditing(n), let editor = ic.cellEditor as? NSTextView else { return false }
        editor.string = text
        editor.doCommand(by: commit ? #selector(NSResponder.insertNewline(_:)) : #selector(NSResponder.cancelOperation(_:)))
        t.pump(0.1)
        return true
    }

    /// The user's Auto Refresh setting is put back after a scenario that clicks the checkbox.
    static func liveKeepAutoRefreshSetting() -> () -> Void {
        let key = "STalkInspectorAutoRefresh"
        let saved = UserDefaults.standard.object(forKey: key)
        return { if let s = saved { UserDefaults.standard.set(s, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
    }

    static func liveStatus(_ ic: InspectorWindowController) -> String { ic.statusLabel.stringValue }

    // MARK: the Gallery date picker (the reported case)

    static func inspectorLiveGallery(_ t: STSelfTest) {
        let path = (repo as NSString).appendingPathComponent("Examples/15_Gallery/Gallery.stui")
        guard let ui = ev(t, "LiveGallery := sys loadUI: '\(path)'. LiveGallery show. LiveGallery") as? STUIInstance,
              let picker = ui.at("date") as? NSDatePicker else { t.fail("Gallery.stui did not load with a date picker"); return }
        let ic = STalk.shared.inspect(ui as AnyObject)
        ic.window?.setFrame(NSRect(x: 60, y: 60, width: 760, height: 620), display: true)
        ic.window?.makeKeyAndOrderFront(nil)
        t.pump(0.2)
        // Find the date picker the way a user does: the UI's root view, its subviews, the NSDatePicker row.
        guard let subviews = liveRow(t, ic, ["Properties — STUIInstance", "rootView", "Properties — NSView", "subviews"]) else { return }
        guard let pickerRow = ic.expand(subviews).first(where: { $0.value === picker }) else { t.fail("no row for the date picker among the subviews"); return }
        ic.expand(pickerRow)
        guard let group = pickerRow.child(named: "Properties — NSDatePicker"), let row = ic.expand(group).first(where: { $0.name == "dateValue" }) else {
            t.fail("no dateValue row"); return
        }
        liveShow(ic, row)
        let shown = row.valueText
        t.check(row.value is NSDate && shown.hasPrefix("20"), "dateValue shows the picker's date", shown)

        // The date changes in the window (here: from code); the row follows on the next refresh.
        picker.dateValue = Date(timeIntervalSince1970: 86_400 * 365)
        t.check(row.valueText == shown, "nothing changes before a refresh")
        ic.refresh()
        t.check(row.valueText.hasPrefix("1971-01-01"), "after a refresh the row shows the new date", row.valueText)
        // …and without calling anything: the real timer.
        picker.dateValue = Date(timeIntervalSince1970: 86_400 * 730)
        t.check(t.wait(3) { row.valueText.hasPrefix("1972-01-01") }, "the timer updates the row by itself", row.valueText)
        let cell = (ic.outline.view(atColumn: 1, row: ic.outline.row(forItem: row), makeIfNecessary: false) as? NSTableCellView)?.textField
        t.check(cell?.stringValue.hasPrefix("1972-01-01") == true, "the cell on screen shows it too", cell?.stringValue ?? "no cell")

        // Editing the row changes the picker.
        t.check(liveType(t, ic, row, "NSDate dateWithTimeIntervalSince1970: 0"), "the dateValue cell starts editing")
        t.check(picker.dateValue == Date(timeIntervalSince1970: 0), "editing the row sets the picker's date", "\(picker.dateValue)")
        t.check(row.valueText.hasPrefix("1970-01-01") && liveStatus(ic).isEmpty, "the row shows the written date", row.valueText + " / " + liveStatus(ic))
        // `self` is the owner of the row (the picker).
        liveType(t, ic, row, "self dateValue addTimeInterval: 86400")
        t.check(picker.dateValue == Date(timeIntervalSince1970: 86_400), "self in the expression is the row's owner", "\(picker.dateValue) \(liveStatus(ic))")

        // A value of the wrong type: not written, the status line says what was expected and what was given.
        liveType(t, ic, row, "'not a date'")
        t.check(picker.dateValue == Date(timeIntervalSince1970: 86_400), "a string is not written to dateValue", "\(picker.dateValue)")
        let s = liveStatus(ic)
        t.check(s.contains("dateValue expects NSDate") && s.contains("'not a date'") && s.contains("NSString"), "the status line shows the mismatch", s)
        t.check(row.valueText.hasPrefix("1970-01-02"), "the row still shows the old value", row.valueText)
        t.snapshot(ic.window, "inspector-live-mismatch")
        // A syntax error: not written, shown.
        liveType(t, ic, row, "3 +")
        t.check(picker.dateValue == Date(timeIntervalSince1970: 86_400) && liveStatus(ic).contains("SyntaxError"), "a syntax error changes nothing and is shown", liveStatus(ic))
        // An evaluation error.
        liveType(t, ic, row, "self zork")
        t.check(picker.dateValue == Date(timeIntervalSince1970: 86_400) && liveStatus(ic).contains("zork"), "an evaluation error changes nothing and is shown", liveStatus(ic))
        // A good edit clears the status line.
        liveType(t, ic, row, "NSDate dateWithTimeIntervalSince1970: 86400 * 3")
        t.check(liveStatus(ic).isEmpty && row.valueText.hasPrefix("1970-01-04"), "a good edit clears the status line", liveStatus(ic))
        ic.outline.selectRowIndexes(IndexSet(integer: ic.outline.row(forItem: row)), byExtendingSelection: false)
        t.snapshot(ic.window, "inspector-live-edit")
        ev(t, "Smalltalk at: #LiveGallery put: nil")
    }

    // MARK: property types

    static func inspectorLiveTypes(_ t: STSelfTest) {
        let w = testWindow("Live Types")
        let field = NSTextField(string: "before")
        field.frame = NSRect(x: 10, y: 10, width: 120, height: 22)
        let slider = NSSlider(value: 2, minValue: 0, maxValue: 10, target: nil, action: nil)
        w.contentView?.addSubview(field)
        w.contentView?.addSubview(slider)

        let ic = STalk.shared.inspect(field as AnyObject)
        ic.window?.setFrame(NSRect(x: 60, y: 60, width: 760, height: 620), display: true)
        ic.window?.makeKeyAndOrderFront(nil)
        t.pump(0.2)
        func prop(_ group: String, _ name: String) -> InspectorNode? { liveRow(t, ic, ["Properties — " + group, name]) }
        func edit(_ group: String, _ name: String, _ text: String) -> String {
            guard let n = prop(group, name) else { return "no row" }
            if !liveType(t, ic, n, text) { return "did not start editing: \(ic.reasonNotEditable(n) ?? "?")" }
            return liveStatus(ic)
        }

        // String
        var s = edit("NSControl", "stringValue", "'after', '!'")
        t.check(field.stringValue == "after!" && s.isEmpty, "string property", field.stringValue + " " + s)
        t.check(prop("NSControl", "stringValue")?.valueText == "'after!'", "the row shows the string")
        s = edit("NSControl", "stringValue", "42")
        t.check(field.stringValue == "after!" && s.contains("expects NSString") && s.contains("42"), "a number is not written to a string property", s)
        // nil to a property that does not take it: the setter raises, the bridge catches it, nothing is lost.
        s = edit("NSControl", "stringValue", "nil")
        t.check(NSApp.isRunning && (field.stringValue == "after!" ? s.contains("not changed") : s.isEmpty), "nil to stringValue is safe", "\(field.stringValue) / \(s)")
        field.stringValue = "after!"

        // Boolean
        s = edit("NSView", "hidden", "true")
        t.check(field.isHidden && s.isEmpty, "Boolean property", s)
        s = edit("NSView", "hidden", "1")
        t.check(field.isHidden && s.contains("expects BOOL") && s.contains("1"), "a number is not written to a BOOL property", s)
        s = edit("NSView", "hidden", "nil")
        t.check(field.isHidden && s.contains("expects BOOL") && s.contains("nil"), "nil is not written to a BOOL property", s)
        s = edit("NSView", "hidden", "false")
        t.check(!field.isHidden && s.isEmpty, "Boolean property back to false", s)

        // Struct
        s = edit("NSView", "frame", "20@30 extent: 150@24")
        t.check(field.frame == NSRect(x: 20, y: 30, width: 150, height: 24) && s.isEmpty, "struct property (NSRect)", "\(field.frame) \(s)")
        s = edit("NSView", "frame", "3@4")
        t.check(field.frame == NSRect(x: 20, y: 30, width: 150, height: 24) && s.contains("expects NSRect") && s.contains("3@4"), "a point is not written to a rect property", s)
        s = edit("NSView", "frame", "'text'")
        t.check(field.frame.width == 150 && s.contains("expects NSRect"), "a string is not written to a rect property", s)

        // Color (object class) and nil to a nullable object property
        s = edit("NSTextField", "textColor", "NSColor redColor")
        t.check(field.textColor == NSColor.red && s.isEmpty, "color property", s)
        s = edit("NSTextField", "textColor", "'red'")
        t.check(field.textColor == NSColor.red && s.contains("expects NSColor") && s.contains("'red'"), "a string is not written to a color property", s)
        s = edit("NSTextField", "backgroundColor", "nil")
        t.check(field.backgroundColor == nil && s.isEmpty, "nil to an object property", s)

        // Integers and their ranges
        s = edit("NSControl", "intValue", "7")
        t.check(field.intValue == 7 && s.isEmpty, "int property", s)
        s = edit("NSControl", "intValue", "3000000000")
        t.check(field.intValue == 7 && s.contains("expects int") && s.contains("out of range"), "an out-of-range number is not written", s)
        s = edit("NSControl", "intValue", "1.5")
        t.check(field.intValue == 7 && s.contains("expects int"), "a fraction is not written to an int property", s)
        s = edit("NSControl", "intValue", "nil")
        t.check(field.intValue == 7 && s.contains("expects int") && s.contains("nil"), "nil is not written to a numeric property", s)
        s = edit("NSControl", "intValue", "true")
        t.check(field.intValue == 7 && s.contains("expects int"), "a Boolean is not written to a numeric property", s)
        s = edit("NSControl", "tag", "'x'")
        t.check(s.contains("expects NSInteger"), "a string is not written to an NSInteger property", s)

        // Not editable: read-only properties, ivars, groups, the root.
        if let sup = prop("NSView", "superview") {
            t.check(!sup.isEditable && ic.reasonNotEditable(sup)?.contains("read-only") == true, "a read-only property is not editable", ic.reasonNotEditable(sup) ?? "editable")
            t.check(!ic.beginEditing(sup) && !ic.isEditingCell, "it does not start editing")
            let cell = (ic.outline.view(atColumn: 1, row: ic.outline.row(forItem: sup), makeIfNecessary: true) as? NSTableCellView)?.textField
            t.check(cell?.isEditable == false && cell?.toolTip?.contains("Not editable: read-only property") == true, "its cell is a label with the reason in the tooltip", cell?.toolTip ?? "no cell")
            t.check(!ic.commitEdit(sup, text: "nil") && field.superview != nil && liveStatus(ic).contains("not editable"), "committing to it changes nothing", liveStatus(ic))
        }
        if let editable = prop("NSControl", "stringValue") {
            let cell = (ic.outline.view(atColumn: 1, row: ic.outline.row(forItem: editable), makeIfNecessary: true) as? NSTableCellView)?.textField
            t.check(cell?.isEditable == true && cell?.toolTip?.contains("NSString") == true, "an editable cell is an edit field; the tooltip names the type", cell?.toolTip ?? "no cell")
        }
        if let ivars = ic.root.children.first(where: { $0.name.hasPrefix("Instance variables — ") }) {
            let kids = ic.expand(ivars)
            t.check(!ivars.isEditable && !kids.isEmpty && kids.allSatisfy { !$0.isEditable }, "ivar rows and group rows are not editable")
        } else { t.fail("no ivar group") }
        t.check(!ic.root.isEditable, "the root row is not editable")

        // A setter that normalises: the slider clamps, the row shows what the object now holds.
        let ic2 = STalk.shared.inspect(slider as AnyObject)
        t.pump(0.1)
        if let dv = liveRow(t, ic2, ["Properties — NSControl", "doubleValue"]) {
            liveType(t, ic2, dv, "7.5")
            t.check(slider.doubleValue == 7.5 && dv.valueText == "7.5", "double property", "\(slider.doubleValue) \(liveStatus(ic2))")
            liveType(t, ic2, dv, "99")
            t.check(slider.doubleValue == 10 && dv.valueText.hasPrefix("10"), "the row shows the value after the setter clamped it", dv.valueText)
            liveType(t, ic2, dv, "3", commit: false)
            t.check(slider.doubleValue == 10 && !ic2.isEditingCell, "Esc cancels the edit")
        }
        t.snapshot(ic.window, "inspector-live-types")
    }

    // MARK: Smalltalk slots and collections

    static func inspectorLiveSmalltalk(_ t: STSelfTest) {
        ev(t, """
        NSObject subclass: LiveInspected [
            | title count items table fixed inner |
            init [ super init. title := 'slots'. count := 3. items := {1. 2. 3}. table := #{ #a -> 1 }. fixed := #(1 2 3). ^ self ]
            count [ ^ count ]
            title [ ^ title ]
            items [ ^ items ]
            table [ ^ table ]
            inner [ ^ inner ]
            inner: x [ inner := x ]
        ]
        """)
        guard let obj = ev(t, "LiveObj := LiveInspected new. LiveObj") else { return }
        let ic = STalk.shared.inspect(obj)
        ic.window?.setFrame(NSRect(x: 60, y: 60, width: 700, height: 620), display: true)
        ic.window?.makeKeyAndOrderFront(nil)
        t.pump(0.2)
        func slot(_ name: String) -> InspectorNode? { liveRow(t, ic, ["Slots", name]) }
        func num(_ code: String) -> Int { (ev(t, code) as? NSNumber)?.intValue ?? -999 }

        // Slots take any object; self is the object.
        if let count = slot("count") {
            liveType(t, ic, count, "self count * 14")
            t.check(num("LiveObj count") == 42 && count.valueText == "42", "editing a slot", "\(num("LiveObj count")) \(liveStatus(ic))")
            liveType(t, ic, count, "'any object'")
            t.check((ev(t, "LiveObj count") as? String) == "any object" && liveStatus(ic).isEmpty, "a slot takes any object")
            liveType(t, ic, count, "nil")
            t.check(ev(t, "LiveObj count isNil") === stTrue && count.valueText == "nil", "nil in a slot")
            liveType(t, ic, count, "1 foo: 2")
            t.check(ev(t, "LiveObj count isNil") === stTrue && liveStatus(ic).contains("foo:"), "an error leaves the slot unchanged", liveStatus(ic))
        }
        // Mutable array element and dictionary value.
        if let items = slot("items") {
            let els = ic.expand(items)
            t.check(els.count == 3 && els.allSatisfy { $0.isEditable }, "elements of a mutable array are editable")
            liveType(t, ic, els[1], "'two'")
            t.check((ev(t, "LiveObj items at: 1") as? String) == "two" && els[1].valueText == "'two'", "editing an array element", liveStatus(ic))
            liveType(t, ic, els[2], "nil")
            t.check(ev(t, "(LiveObj items at: 2) isNil") === stTrue && num("LiveObj items size") == 3 && els[2].valueText == "nil", "nil in an array element (stored as NSNull)", liveStatus(ic))
            t.check(items.valueText.contains("'two'"), "the parent row shows the edited array", items.valueText)
        }
        if let table = slot("table") {
            let rows = ic.expand(table)
            liveType(t, ic, rows[0], "self size + 10")
            t.check(num("LiveObj table at: #a") == 11 && rows[0].valueText == "11", "editing a dictionary value (self is the dictionary)", liveStatus(ic))
        }
        // Immutable array: not editable.
        if let fixed = slot("fixed") {
            let els = ic.expand(fixed)
            t.check(els.count == 3 && els.allSatisfy { !$0.isEditable } && ic.reasonNotEditable(els[0])?.contains("immutable") == true,
                    "elements of an immutable array are not editable", ic.reasonNotEditable(els[0]) ?? "editable")
            t.check(!ic.beginEditing(els[0]), "they do not start editing")
            t.check(fixed.isEditable, "the slot holding it is editable")
        }
        ic.window?.contentView?.layoutSubtreeIfNeeded()
        t.snapshot(ic.window, "inspector-live-slots")
        ev(t, "Smalltalk at: #LiveObj put: nil")
    }

    // MARK: following changes

    static func inspectorLiveFollow(_ t: STSelfTest) {
        ev(t, """
        NSObject subclass: LiveFollowed [
            | title items table inner |
            init [ super init. title := 'one'. items := {1. 2}. table := #{ #a -> 1 }. ^ self ]
            title [ ^ title ]
            title: x [ title := x ]
            items [ ^ items ]
            items: x [ items := x ]
            table [ ^ table ]
            inner [ ^ inner ]
            inner: x [ inner := x ]
        ]
        """)
        guard let obj = ev(t, "LiveF := LiveFollowed new. LiveF inner: LiveFollowed new. LiveF") else { return }
        let ic = STalk.shared.inspect(obj)
        ic.window?.setFrame(NSRect(x: 60, y: 60, width: 700, height: 700), display: true)
        ic.window?.makeKeyAndOrderFront(nil)
        // The timer is tested separately: here every refresh is explicit.
        let restore = liveKeepAutoRefreshSetting()
        defer { restore() }
        if ic.isAutoRefreshOn { ic.autoRefreshCheckbox.performClick(nil) }
        t.pump(0.2)
        guard let title = liveRow(t, ic, ["Slots", "title"]), let items = liveRow(t, ic, ["Slots", "items"]),
              let table = liveRow(t, ic, ["Slots", "table"]), let inner = liveRow(t, ic, ["Slots", "inner"]) else { return }
        ic.expand(items); ic.expand(table)
        guard let innerSlots = ic.expand(inner).first(where: { $0.name == "Slots" }) else { t.fail("no Slots under inner"); return }
        ic.expand(innerSlots)
        guard let innerItems = innerSlots.child(named: "items") else { t.fail("no inner items"); return }
        ic.expand(innerItems)
        ic.window?.displayIfNeeded()
        t.check(ic.refresh() == 0, "a refresh with nothing changed changes no row")

        // A slot.
        let titleRow = ic.outline.row(forItem: title)
        ic.outline.selectRowIndexes(IndexSet(integer: titleRow), byExtendingSelection: false)
        ev(t, "LiveF title: 'two'")
        t.check(title.valueText == "'one'", "a slot row is unchanged before the refresh")
        t.check(ic.refresh() >= 1 && title.valueText == "'two'", "a slot row follows the object", title.valueText)
        t.check(ic.outline.selectedRow == titleRow && ic.outline.isItemExpanded(items), "selection and expansion are kept")
        // A different class in the slot: the Class cell too.
        ev(t, "LiveF title: 7")
        ic.refresh()
        t.check(title.valueText == "7" && title.classText == "NSNumber", "the Class column follows", title.classText)

        // An array that grows and shrinks.
        ic.outline.selectRowIndexes(IndexSet(integer: ic.outline.row(forItem: table)), byExtendingSelection: false)
        ev(t, "LiveF items add: 3; add: 4")
        ic.refresh()
        t.check(items.children.map { $0.name } == ["[0]", "[1]", "[2]", "[3]"] && items.children.map { $0.valueText } == ["1", "2", "3", "4"],
                "an array that grew gets rows", "\(items.children.map { $0.valueText })")
        t.check(ic.outline.row(forItem: items.children[3]) >= 0 && items.valueText == "#(1 2 3 4)", "the new rows are in the outline; the parent's text follows", items.valueText)
        t.check(ic.outline.selectedRow == ic.outline.row(forItem: table) && ic.outline.selectedRow >= 0, "the selected row stays selected although it moved")
        let kept = items.children[0]
        ev(t, "LiveF items removeLast; removeLast; removeLast")
        ic.refresh()
        t.check(items.children.count == 1 && items.children[0] === kept && ic.outline.isItemExpanded(items), "an array that shrank loses rows", "\(items.children.count)")
        // An element replaced in place.
        ev(t, "LiveF items at: 0 put: 'x'")
        ic.refresh()
        t.check(kept.valueText == "'x'", "an element replaced in place", kept.valueText)

        // A dictionary key added and removed.
        ev(t, "LiveF table at: #b put: 2")
        ic.refresh()
        t.check(table.children.map { $0.name } == ["#a", "#b"], "a key added to a dictionary", "\(table.children.map { $0.name })")
        ev(t, "LiveF table removeKey: #a. LiveF table at: #c put: 3")
        ic.refresh()
        t.check(table.children.map { $0.name } == ["#b", "#c"] && table.children.map { $0.valueText } == ["2", "3"], "a key replaced (same size)", "\(table.children.map { $0.name })")

        // An expanded row that now holds another object: its rows are rebuilt and stay expanded.
        liveShow(ic, innerItems)
        let oldInner = inner.value
        ev(t, "| n | n := LiveFollowed new. n title: 'fresh'. n items: {7. 8. 9}. LiveF inner: n")
        ic.refresh()
        t.check(inner.value !== oldInner && inner.value != nil, "the row holds the new object")
        t.check(ic.outline.isItemExpanded(inner) && ic.outline.isItemExpanded(innerSlots) && ic.outline.isItemExpanded(innerItems),
                "the rows under it stay expanded (names match)")
        t.check(innerSlots.child(named: "title")?.valueText == "'fresh'" && innerItems.children.map { $0.valueText } == ["7", "8", "9"],
                "they show the new object's values", "\(innerItems.children.map { $0.valueText })")
        t.check(ic.outline.row(forItem: innerItems.children[2]) >= 0, "the new element rows are in the outline")
        // …and editing a row under it writes to the new object.
        liveType(t, ic, innerItems.children[0], "70")
        t.check((ev(t, "LiveF inner items first") as? NSNumber)?.intValue == 70 && liveStatus(ic).isEmpty, "an edit under it goes to the new object", liveStatus(ic))
        // The slot becomes nil: no children any more.
        ev(t, "LiveF inner: nil")
        ic.refresh()
        t.check(inner.valueText == "nil" && !ic.outline.isExpandable(inner) && ic.outline.row(forItem: innerSlots) < 0, "a row that became nil loses its rows")

        // No update while a cell is being edited.
        liveShow(ic, title)
        t.check(ic.beginEditing(title) && ic.isEditingCell, "editing a cell")
        ic.cellEditor?.string = "'typing'"
        t.snapshot(ic.window, "inspector-live-editing")
        t.check(ic.isEditingCell && ic.cellEditor?.string == "'typing'", "the edit survives a redraw")
        ev(t, "LiveF title: 'changed meanwhile'")
        t.check(ic.refresh() == 0 && title.valueText == "7" && ic.cellEditor?.string == "'typing'", "nothing is refreshed while a cell is being edited", title.valueText)
        (ic.cellEditor as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        t.pump(0.1)
        t.check(!ic.isEditingCell && (ev(t, "LiveF title") as? String) == "changed meanwhile", "Esc ends the edit without writing")
        ic.refresh()
        t.check(title.valueText == "'changed meanwhile'", "after the edit the row follows again", title.valueText)
        // Leaving the field (a click elsewhere) cancels too: only Return writes.
        t.check(ic.beginEditing(title), "editing again")
        ic.cellEditor?.string = "'left behind'"
        ic.window?.makeFirstResponder(ic.evalView)
        t.pump(0.1)
        t.check(!ic.isEditingCell && (ev(t, "LiveF title") as? String) == "changed meanwhile" && title.valueText == "'changed meanwhile'",
                "leaving the field cancels the edit", title.valueText)
        let shownCell = (ic.outline.view(atColumn: 1, row: ic.outline.row(forItem: title), makeIfNecessary: false) as? NSTableCellView)?.textField
        t.check(shownCell?.stringValue == "'changed meanwhile'", "the cell shows the value again, not the typed text", shownCell?.stringValue ?? "no cell")

        // The root row's own description.
        let list = ev(t, "LiveList := {1}. LiveList")
        let ic2 = STalk.shared.inspect(list)
        t.pump(0.1)
        t.check(ic2.root.valueText == "#(1)", "root of an array", ic2.root.valueText)
        ev(t, "LiveList add: 2")
        ic2.refresh()
        t.check(ic2.root.valueText == "#(1 2)" && ic2.root.children.count == 2 && ic2.outline.numberOfRows == 3, "the root row's description and rows follow", ic2.root.valueText)
        ev(t, "LiveList removeAll")
        ic2.refresh()
        t.check(ic2.root.valueText == "#()" && ic2.outline.numberOfRows == 1, "an emptied root", ic2.root.valueText)
        ev(t, "LiveList add: 5")
        ic2.refresh()
        t.check(ic2.outline.isExpandable(ic2.root) && ic2.root.children.count == 1, "a root that has elements again is expandable")
        t.snapshot(ic.window, "inspector-live-follow")
        ev(t, "Smalltalk at: #LiveF put: nil. Smalltalk at: #LiveList put: nil")
    }

    // MARK: the timer, Auto Refresh, Refresh, closing

    static func inspectorLiveTimer(_ t: STSelfTest) {
        let restore = liveKeepAutoRefreshSetting()
        defer { restore() }
        UserDefaults.standard.removeObject(forKey: "STalkInspectorAutoRefresh")

        weak var weakObject: NSObject?
        weak var weakController: InspectorWindowController?
        weak var weakTimerOwner: NSWindow?
        autoreleasepool {
            let field = NSTextField(string: "one")
            weakObject = field
            let ic = STalk.shared.inspect(field as AnyObject)
            weakController = ic
            weakTimerOwner = ic.window
            ic.window?.makeKeyAndOrderFront(nil)
            t.pump(0.2)
            t.check(ic.isAutoRefreshOn && ic.isRefreshTimerRunning, "Auto Refresh is on by default and the timer runs")
            guard let row = liveRow(t, ic, ["Properties — NSControl", "stringValue"]) else { return }
            field.stringValue = "two"
            t.check(t.wait(3) { row.valueText == "'two'" }, "the timer updates a property row", row.valueText)

            // Off: nothing until Refresh.
            ic.autoRefreshCheckbox.performClick(nil)
            t.check(!ic.isAutoRefreshOn && UserDefaults.standard.object(forKey: "STalkInspectorAutoRefresh") as? Bool == false, "switching Auto Refresh off is remembered")
            field.stringValue = "three"
            t.pump(1.3)
            t.check(row.valueText == "'two'", "with Auto Refresh off the row does not follow", row.valueText)
            ic.refreshButton.performClick(nil)
            t.check(row.valueText == "'three'", "the Refresh button reads the rows again", row.valueText)
            // ⌘R reaches the button while the inspector is the key window.
            field.stringValue = "four"
            if let w = ic.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: w.windowNumber,
                                                             context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15) {
                t.check(w.performKeyEquivalent(with: e) && row.valueText == "'four'", "⌘R refreshes", row.valueText)
            }
            // A new inspector starts with the remembered setting.
            let ic2 = STalk.shared.inspect(field as AnyObject)
            t.check(!ic2.isAutoRefreshOn, "a new inspector starts with Auto Refresh off")
            ic2.window?.close()
            // On again: an immediate refresh, then the timer.
            field.stringValue = "five"
            ic.autoRefreshCheckbox.performClick(nil)
            t.check(ic.isAutoRefreshOn && row.valueText == "'five'", "switching it on refreshes at once", row.valueText)
            field.stringValue = "six"
            t.check(t.wait(3) { row.valueText == "'six'" }, "and the timer follows again")

            // Closing the window stops the timer.
            ic.window?.close()
            t.check(!ic.isRefreshTimerRunning, "closing the window stops the timer")
            field.stringValue = "seven"
            t.pump(0.8)
            t.check(row.valueText == "'six'", "a closed inspector reads nothing")
        }
        t.pump(0.3)
        autoreleasepool { t.pump(0.2) }
        t.check(weakController == nil, "the closed inspector is released")
        t.check(weakObject == nil, "the inspected object is released with it")
        _ = weakTimerOwner
    }

    // MARK: awkward objects

    static func inspectorLiveAwkward(_ t: STSelfTest) {
        // Defined and created before the debugger is attached: the user's own sends to such objects may pause
        // (they are evaluations); the inspector's reads never do. The objects are changed from Swift below.
        define(t, """
        NSObject subclass: LiveAwkward [
            | a list |
            init [ super init. a := 1. list := {1. 2}. ^ self ]
            description [ ^ nil liveDesc ]
            class [ ^ nil liveClass ]
            hash [ ^ nil liveHash ]
            isEqual: o [ ^ nil liveEqual ]
        ]
        Smalltalk at: #LiveAwk1 put: LiveAwkward new.
        Smalltalk at: #LiveAwkList1 put: (NSMutableArray arrayWithObject: LiveAwk1).
        Smalltalk at: #LiveAwk2 put: LiveAwkward new.
        Smalltalk at: #LiveAwkList2 put: (NSMutableArray arrayWithObject: LiveAwk2).
        """)
        func body(_ label: String, _ suffix: String) {
            let I = STalk.shared.interpreter
            guard let awk = I.globals["LiveAwk" + suffix]?.value, let list = I.globals["LiveAwkList" + suffix]?.value else { t.fail("no awkward object"); return }
            let ic = STalk.shared.inspect(awk)
            ic.window?.makeKeyAndOrderFront(nil)
            t.pump(0.1)
            guard let a = liveRow(t, ic, ["Slots", "a"]) else { return }
            t.check(ic.root.valueText == "a LiveAwkward" && a.valueText == "1", "\(label): an awkward object is shown", ic.root.valueText + " " + a.valueText)
            STInterpreter.setSlotValue(of: awk, name: "a", to: NSNumber(value: 2))
            ic.refresh()
            t.check(a.valueText == "2" && ic.root.valueText == "a LiveAwkward", "\(label): its slot rows follow", a.valueText)
            t.check(!a.isEditable && ic.reasonNotEditable(a)?.contains("basic methods") == true && !ic.beginEditing(a), "\(label): its rows are not editable")
            t.check(!ic.commitEdit(a, text: "5") && a.valueText == "2", "\(label): committing to one changes nothing")
            // An array holding it: expanded, refreshed, grown.
            let ic2 = STalk.shared.inspect(list)
            ic2.window?.makeKeyAndOrderFront(nil)
            t.pump(0.1)
            for c in ic2.expand(ic2.root) { for g in ic2.expand(c) { ic2.expand(g) } }
            t.check(ic2.refresh() == 0, "\(label): refreshing an array holding it changes nothing")
            _ = list.perform(NSSelectorFromString("addObject:"), with: awk)
            _ = list.perform(NSSelectorFromString("addObject:"), with: NSNumber(value: 3))
            ic2.refresh()
            t.check(ic2.root.children.count == 3 && ic2.root.children[1].valueText == "a LiveAwkward", "\(label): an array holding it follows", "\(ic2.root.children.count)")
            // An element of that array can be replaced (the array is the owner).
            liveType(t, ic2, ic2.root.children[2], "4")
            t.check(ic2.root.children[2].valueText == "4" && liveStatus(ic2).isEmpty, "\(label): editing an element next to it", liveStatus(ic2))
            // The real timer, for more than two ticks.
            STInterpreter.setSlotValue(of: awk, name: "a", to: NSNumber(value: 9))
            t.check(t.wait(3) { a.valueText == "9" }, "\(label): the timer follows its slots")
            t.pump(1.2)
            t.check(NSApp.isRunning && ic.window?.isVisible == true, "\(label): the timer ran over awkward objects without a crash")
            for w in [ic, ic2] { w.window?.close() }
            t.pump(0.1)
        }
        body("no debugger", "1")
        // With the debugger attached, displaying and refreshing never pause (an unexpected pause fails the scenario).
        withDebugger(t) { _ in body("debugger", "2") }

        // A getter that raises: the error text is shown and repeated refreshes change nothing (no spam).
        guard let cls = NSClassFromString("STThrowingPropertyTestObject") as? NSObject.Type else { t.fail("test class missing"); return }
        let before = STalk.shared.transcript.history.count
        let ic = STalk.shared.inspect(cls.init() as AnyObject)
        ic.window?.makeKeyAndOrderFront(nil)
        t.pump(0.1)
        if let boom = liveRow(t, ic, ["Properties — STThrowingPropertyTestObject", "boom"]) {
            let text = boom.valueText
            let changes = ic.refresh() + ic.refresh()
            t.pump(1.2)
            t.check(text.hasPrefix("<error:") && changes == 0 && boom.valueText == text, "a raising getter is shown once; refreshing it changes nothing", "\(changes) \(boom.valueText)")
            t.check(STalk.shared.transcript.history.count == before, "nothing is written to the Transcript")
        }
    }
}

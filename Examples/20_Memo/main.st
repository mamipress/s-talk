"Memo: a small text editor that saves documents (chapter 20).
 Open this directory as a project in STalkApp
 (`swift run STalkApp Examples/20_Memo`).
 MemoDocument is the model, Memo.stui the window, MemoController connects them."

| app menu top |
app := NSApplication sharedApplication.

"A Memo menu in the menu bar. Save / Save As use the existing File menu (⌘S / ⇧⌘S)."
(app mainMenu itemWithTitle: 'Memo') isNil ifTrue: [
    menu := NSMenu alloc initWithTitle: 'Memo'.
    (menu addItemWithTitle: 'New Memo' action: nil keyEquivalent: 'n')
        setKeyEquivalentModifierMask:
            NSEventModifierFlagOption | NSEventModifierFlagCommand;
        onAction: [:sender | MemoController open].
    (menu addItemWithTitle: 'Open Memo…' action: nil keyEquivalent: 'o')
        setKeyEquivalentModifierMask:
            NSEventModifierFlagOption | NSEventModifierFlagCommand;
        onAction: [:sender | MemoController openFromPanel].
    top := NSMenuItem alloc initWithTitle: 'Memo' action: nil keyEquivalent: ''.
    top setSubmenu: menu.
    app mainMenu addItem: top].

MemoController open.

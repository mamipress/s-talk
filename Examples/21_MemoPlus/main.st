"MemoPlus: Memo (chapter 20) grown into a notebook (chapter 21).
 Open this directory as a project in STalkApp
 (`swift run STalkApp Examples/21_MemoPlus`).
 Note and Notebook are the model (saved as JSON), Notebook.stui the two-pane window,
 NotebookController connects them, MemoSettings keeps the preferences."

| app menu top recent |
app := NSApplication sharedApplication.

(app mainMenu itemWithTitle: 'Memo') isNil ifTrue: [
    menu := NSMenu alloc initWithTitle: 'Memo'.
    (menu addItemWithTitle: 'New Notebook' action: nil keyEquivalent: 'n')
        setKeyEquivalentModifierMask:
            NSEventModifierFlagOption | NSEventModifierFlagCommand;
        onAction: [:sender | NotebookController open].
    (menu addItemWithTitle: 'Open Notebook…' action: nil keyEquivalent: 'o')
        setKeyEquivalentModifierMask:
            NSEventModifierFlagOption | NSEventModifierFlagCommand;
        onAction: [:sender | NotebookController openFromPanel].
    top := NSMenuItem alloc initWithTitle: 'Memo' action: nil keyEquivalent: ''.
    top setSubmenu: menu.
    app mainMenu addItem: top].

"Start with the notebook used last time, if it is still there."
recent := MemoSettings recentPaths.
(recent notEmpty and: [NSFileManager defaultManager fileExistsAtPath: recent first])
    ifTrue: [NotebookController openPath: recent first]
    ifFalse: [NotebookController open].

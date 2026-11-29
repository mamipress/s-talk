NSObject subclass: NotebookController [
    "Owner of Notebook.stui: one controller per notebook window.
     Left: a table listing the notes (this object is its data source).
     Right: title and body of the selected note.
     As in Memo (chapter 20) it is also the window's delegate."
    | ui table titleField bodyView statusLabel recentPopUp sizeStepper sizeLabel
      document |
    <protocol: NSWindowDelegate>
    <protocol: NSTableViewDataSource>
    <protocol: NSTableViewDelegate>

    Directory := sys currentFile stringByDeletingLastPathComponent.
    OpenBooks := NSMutableArray new.

    NotebookController class >> open [ ^ self new openWindow ]

    NotebookController class >> openPath: aPath [
        | c |
        c := self open.
        c load: aPath.
        ^ c
    ]

    NotebookController class >> openFromPanel [
        | p |
        p := self askOpenPath.
        p isNil ifTrue: [^ nil].
        ^ self openPath: p
    ]

    NotebookController class >> askOpenPath [
        | panel |
        panel := NSOpenPanel openPanel.
        panel setAllowsMultipleSelection: false.
        panel runModal = NSModalResponseOK ifFalse: [^ nil].
        ^ panel URL path
    ]

    NotebookController class >> openBooks [ ^ OpenBooks ]

    openWindow [
        document := Notebook new.
        ui := sys
            loadUI: (Directory stringByAppendingPathComponent: 'Notebook.stui')
            owner: self.
        ui window setDelegate: self.
        bodyView setAllowsUndo: true.
        OpenBooks isEmpty ifFalse: [
            ui window cascadeTopLeftFromPoint:
                (OpenBooks last window cascadeTopLeftFromPoint: 0 @ 0)].
        OpenBooks add: self.
        self applyFontSize.
        self refreshRecent.
        self reloadAndSelect: 0.
        self refresh.
        ui show.
        ^ self
    ]

    document [ ^ document ]
    window [ ^ ui window ]
    table [ ^ table ]
    bodyView [ ^ bodyView ]
    titleField [ ^ titleField ]
    undoManager [ ^ ui window undoManager ]

    "The note shown on the right, or nil when no row is selected."
    selectedNote [
        | row |
        row := table selectedRow.
        row < 0 ifTrue: [^ nil].
        ^ document notes at: row
    ]

    "--- showing the state ---"

    refresh [
        | count |
        ui window setTitle: document title.
        ui window setDocumentEdited: document isDirty.
        count := document notes count printString , ' memos — '.
        statusLabel setStringValue: count , (document isDirty
            ifTrue: ['Edited']
            ifFalse: [document path isNil
                ifTrue: ['Not saved yet'] ifFalse: [document path]])
    ]

    reloadAndSelect: row [
        table reloadData.
        (row >= 0 and: [row < document notes count])
            ifTrue: [table selectRowIndexes: (NSIndexSet indexSetWithIndex: row)
                byExtendingSelection: false]
            ifFalse: [table deselectAll: nil].
        self showSelectedNote
    ]

    "Copies the selected note into the right pane. The text view's own undo steps
     belong to the note that was shown before, so they are thrown away."
    showSelectedNote [
        | note |
        note := self selectedNote.
        self undoManager removeAllActionsWithTarget: bodyView textStorage.
        titleField setEnabled: note notNil.
        bodyView setEditable: note notNil.
        titleField setStringValue: (note isNil ifTrue: [''] ifFalse: [note title]).
        bodyView setString: (note isNil ifTrue: [''] ifFalse: [note body])
    ]

    noteChanged [
        document markDirty.
        table reloadData.
        self refresh
    ]

    "--- NSTableViewDataSource / NSTableViewDelegate:
         the column identifiers are 'Title' and 'Modified' ---"

    numberOfRowsInTableView: aTableView [ ^ document notes count ]

    tableView: aTableView objectValueForTableColumn: aColumn row: row [
        | note |
        note := document notes at: row.
        ^ aColumn identifier = 'Title'
            ifTrue: [note title] ifFalse: [note modifiedString]
    ]

    tableView: aTableView shouldEditTableColumn: aColumn row: row [ ^ false ]

    "--- actions and events from Notebook.stui ---"

    tableSelectionChanged: sender [ self showSelectedNote ]

    titleFieldChanged: sender [
        | note |
        note := self selectedNote.
        note isNil ifTrue: [^ self].
        note title: titleField stringValue copy.
        self noteChanged
    ]

    bodyViewChanged: sender [
        | note |
        note := self selectedNote.
        note isNil ifTrue: [^ self].
        note body: bodyView string copy.
        self noteChanged
    ]

    addButtonClicked: sender [
        self insertEntry: {Note new. document notes count}.
        self undoManager setActionName: 'Add Memo'.
        ui window makeFirstResponder: titleField
    ]

    deleteButtonClicked: sender [
        | row |
        row := table selectedRow.
        row < 0 ifTrue: [^ self].
        self removeEntry: {document notes at: row. row}.
        self undoManager setActionName: 'Delete Memo'
    ]

    newButtonClicked: sender [ NotebookController open ]

    openButtonClicked: sender [
        | p |
        p := NotebookController askOpenPath.
        p isNil ifTrue: [^ self].
        self openOrReuse: p
    ]

    saveButtonClicked: sender [ self save ]
    saveAsButtonClicked: sender [ self saveAs ]

    recentPopUpClicked: sender [
        | index |
        index := recentPopUp indexOfSelectedItem.
        recentPopUp selectItemAtIndex: 0.
        index > 0
            ifTrue: [self openOrReuse: (MemoSettings recentPaths at: index - 1)]
    ]

    sizeStepperClicked: sender [
        MemoSettings fontSize: sizeStepper integerValue.
        OpenBooks do: [:each | each applyFontSize]
    ]

    windowClosed: sender [ OpenBooks remove: self ]

    "--- undo: each change registers the message that reverses it ---"

    "An entry is {note. index}. Inserting registers the removal as its undo,
     and the other way round, so the same two methods also serve Redo."
    insertEntry: entry [
        document notes insertObject: entry first atIndex: entry last.
        self undoManager registerUndoWithTarget: self
            selector: #removeEntry: object: entry.
        document markDirty.
        self reloadAndSelect: entry last.
        self refresh
    ]

    removeEntry: entry [
        document notes removeObjectAtIndex: entry last.
        self undoManager registerUndoWithTarget: self
            selector: #insertEntry: object: entry.
        document markDirty.
        self reloadAndSelect: (entry last min: document notes count - 1).
        self refresh
    ]

    "--- preferences ---"

    applyFontSize [
        | size |
        size := MemoSettings fontSize.
        bodyView setFont: (NSFont systemFontOfSize: size).
        sizeStepper setIntegerValue: size.
        sizeLabel setStringValue: 'Text size: ' , size printString
    ]

    refreshRecent [
        recentPopUp removeAllItems.
        recentPopUp addItemWithTitle: 'Open Recent'.
        MemoSettings recentPaths do: [:each |
            recentPopUp addItemWithTitle: each stringByAbbreviatingWithTildeInPath]
    ]

    noteRecent: aPath [
        MemoSettings noteRecent: aPath.
        OpenBooks do: [:each | each refreshRecent]
    ]

    "--- File menu (the window's delegate is in the responder chain) ---"

    saveDocument: sender [ self save ]
    saveDocumentAs: sender [ self saveAs ]

    "--- NSWindowDelegate ---"

    windowShouldClose: sender [ ^ self confirmClose ]

    "--- loading and saving ---"

    load: aPath [
        [document readFrom: aPath] on: Error do: [:e |
            MemoSettings forgetRecent: aPath.
            OpenBooks do: [:each | each refreshRecent].
            self showError: e messageText.
            ^ false].
        self undoManager removeAllActions.
        self noteRecent: aPath.
        self reloadAndSelect: 0.
        self refresh.
        ^ true
    ]

    "An untouched new notebook is reused; otherwise the file opens in a new window."
    openOrReuse: aPath [
        (document path isNil and: [document isDirty not])
            ifTrue: [self load: aPath]
            ifFalse: [NotebookController openPath: aPath]
    ]

    save [
        document path isNil ifTrue: [^ self saveAs].
        ^ self writeTo: document path
    ]

    saveAs [
        | p |
        p := self askSavePath.
        p isNil ifTrue: [^ false].
        ^ self writeTo: p
    ]

    writeTo: aPath [
        [document writeTo: aPath] on: Error do: [:e |
            self showError: e messageText.
            ^ false].
        self noteRecent: aPath.
        self refresh.
        ^ true
    ]

    "--- panels and alerts ---"

    askSavePath [
        | panel |
        panel := NSSavePanel savePanel.
        panel setNameFieldStringValue: (document path isNil
            ifTrue: ['Notebook.json'] ifFalse: [document title]).
        panel runModal = NSModalResponseOK ifFalse: [^ nil].
        ^ panel URL path
    ]

    "Answers true when the window may close."
    confirmClose [
        | alert answer |
        document isDirty ifFalse: [^ true].
        alert := NSAlert new.
        alert setMessageText:
            'Do you want to save the changes to "' , document title , '"?'.
        alert setInformativeText:
            'Your changes will be lost if you don''t save them.'.
        alert addButtonWithTitle: 'Save'.
        alert addButtonWithTitle: 'Cancel'.
        alert addButtonWithTitle: 'Don''t Save'.
        answer := alert runModal.
        answer = NSAlertFirstButtonReturn ifTrue: [^ self save].
        ^ answer = NSAlertThirdButtonReturn
    ]

    showError: aString [
        | alert |
        alert := NSAlert new.
        alert setMessageText: 'The notebook could not be read or written.'.
        alert setInformativeText: aString.
        alert runModal
    ]
]

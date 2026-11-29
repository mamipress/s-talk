NSObject subclass: MemoController [
    "Owner of Memo.stui: one controller per memo window.
     Outlets are instance variables, actions are methods.
     It is also the window's delegate, so it is asked before the window closes
     and receives File > Save (saveDocument:)."
    | ui textView statusLabel document |
    <protocol: NSWindowDelegate>

    Directory := sys currentFile stringByDeletingLastPathComponent.
    OpenMemos := NSMutableArray new.

    MemoController class >> open [ ^ self new openWindow ]

    MemoController class >> openPath: aPath [
        | c |
        c := self open.
        c load: aPath.
        ^ c
    ]

    MemoController class >> openMemos [ ^ OpenMemos ]

    "Asks for the file first, so that cancelling leaves no empty window behind."
    MemoController class >> openFromPanel [
        | p |
        p := self askOpenPath.
        p isNil ifTrue: [^ nil].
        ^ self openPath: p
    ]

    MemoController class >> askOpenPath [
        | panel |
        panel := NSOpenPanel openPanel.
        panel setAllowsMultipleSelection: false.
        panel runModal = NSModalResponseOK ifFalse: [^ nil].
        ^ panel URL path
    ]

    openWindow [
        document := MemoDocument new.
        ui := sys loadUI: (Directory stringByAppendingPathComponent: 'Memo.stui')
            owner: self.
        ui window setDelegate: self.
        "Place the new window a little to the lower right of the newest one."
        OpenMemos isEmpty ifFalse: [
            ui window cascadeTopLeftFromPoint:
                (OpenMemos last window cascadeTopLeftFromPoint: 0 @ 0)].
        OpenMemos add: self.
        self refresh.
        ui show.
        ^ self
    ]

    document [ ^ document ]
    window [ ^ ui window ]
    textView [ ^ textView ]

    "Shows the state of the document in the window."
    refresh [
        ui window setTitle: document title.
        ui window setDocumentEdited: document isDirty.
        statusLabel setStringValue: (document isDirty
            ifTrue: ['Edited']
            ifFalse: [document path isNil
                ifTrue: ['Not saved yet'] ifFalse: [document path]])
    ]

    "--- actions and events from Memo.stui ---"

    textViewChanged: sender [
        document text: textView string copy.
        self refresh
    ]

    newButtonClicked: sender [ MemoController open ]

    openButtonClicked: sender [
        | p |
        p := MemoController askOpenPath.
        p isNil ifTrue: [^ self].
        self openOrReuse: p
    ]

    saveButtonClicked: sender [ self save ]
    saveAsButtonClicked: sender [ self saveAs ]

    windowClosed: sender [ OpenMemos remove: self ]

    "--- File menu (the window's delegate is in the responder chain) ---"

    saveDocument: sender [ self save ]
    saveDocumentAs: sender [ self saveAs ]

    "--- NSWindowDelegate ---"

    windowShouldClose: sender [ ^ self confirmClose ]

    "--- loading and saving ---"

    load: aPath [
        [document readFrom: aPath] on: CocoaError do: [:e |
            self showError: e messageText.
            ^ false].
        textView setString: document text.
        self refresh.
        ^ true
    ]

    "An untouched empty window is reused; otherwise the file opens in a new window."
    openOrReuse: aPath [
        (document path isNil and: [document isDirty not])
            ifTrue: [self load: aPath]
            ifFalse: [MemoController openPath: aPath]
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
        [document writeTo: aPath] on: CocoaError do: [:e |
            self showError: e messageText.
            ^ false].
        self refresh.
        ^ true
    ]

    "--- panels and alerts ---"

    askSavePath [
        | panel |
        panel := NSSavePanel savePanel.
        panel setNameFieldStringValue: (document path isNil
            ifTrue: ['Untitled.txt'] ifFalse: [document title]).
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
        alert setMessageText: 'The memo could not be read or written.'.
        alert setInformativeText: aString.
        alert runModal
    ]
]

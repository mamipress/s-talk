NSObject subclass: ContactsController [
    "Owner of Contacts.stui. It keeps the window and the database in step:
     database -> list (reload), selected row -> detail fields (showDetail),
     detail fields -> database (saveButtonClicked:)."
    | ui store rows current
      searchField table countLabel nameField emailField phoneField noteView
      saveButton deleteButton |
    <protocol: NSTableViewDataSource>
    <protocol: NSTableViewDelegate>

    Directory := sys currentFile stringByDeletingLastPathComponent.

    ContactsController class >> directory [ ^ Directory ]

    ContactsController class >> openOn: aPath [ ^ self new openOn: aPath ]

    openOn: aPath [
        store := ContactStore on: aPath.
        store count = 0 ifTrue: [store addSamples].
        rows := #().
        ui := sys
            loadUI: (Directory stringByAppendingPathComponent: 'Contacts.stui')
            owner: self.
        self reload.
        self showDetail.
        ui show.
        ^ self
    ]

    store [ ^ store ]
    rows [ ^ rows ]
    current [ ^ current ]
    window [ ^ ui window ]
    ui [ ^ ui ]

    "The detail text fields, by column name.
     (The note is a text view and is handled separately.)"
    fields [
        ^ #{'name' -> nameField. 'email' -> emailField. 'phone' -> phoneField}
    ]

    "--- database -> list ---"

    "Runs the search again and shows the result;
     keeps the selected contact selected if it is still listed."
    reload [
        | id index |
        id := current isNil ifTrue: [nil] ifFalse: [current at: 'id'].
        rows := store search: searchField stringValue.
        table reloadData.
        countLabel setStringValue:
            rows size printString , ' / ' , store count printString.
        index := nil.
        rows doWithIndex: [:row :i | (row at: 'id') = id ifTrue: [index := i]].
        index isNil
            ifTrue: [current := nil. table deselectAll: nil]
            ifFalse: [
                current := rows at: index.
                table selectRowIndexes: (NSIndexSet indexSetWithIndex: index)
                    byExtendingSelection: false.
                table scrollRowToVisible: index].
        self showDetail
    ]

    "The table asks these two questions whenever it draws (NSTableViewDataSource)."
    numberOfRowsInTableView: aTable [ ^ rows size ]

    tableView: aTable objectValueForTableColumn: aColumn row: index [
        ^ (rows at: index) at: aColumn identifier lowercaseString
    ]

    "--- selected row -> detail ---"

    tableSelectionChanged: sender [
        | index |
        index := table selectedRow.
        current := index < 0 ifTrue: [nil] ifFalse: [rows at: index].
        self showDetail
    ]

    showDetail [
        | editable |
        editable := current notNil.
        self fields keysAndValuesDo: [:column :field |
            field setStringValue:
                (editable ifTrue: [current at: column] ifFalse: ['']).
            field setEnabled: editable].
        noteView setString: (editable ifTrue: [current at: 'note'] ifFalse: ['']).
        noteView setEditable: editable.
        saveButton setEnabled: editable.
        deleteButton setEnabled: editable
    ]

    "--- detail -> database ---"

    "The values now in the detail fields, as a row."
    editedRow [
        | row |
        row := NSMutableDictionary new.
        self fields keysAndValuesDo: [:column :field |
            row at: column put: field stringValue].
        row at: 'note' put: noteView string copy.
        ^ row
    ]

    saveButtonClicked: sender [
        current isNil ifTrue: [^ self].
        store update: (current at: 'id') with: self editedRow.
        self reload
    ]

    "Return in a detail field saves too."
    detailFieldEntered: sender [ self saveButtonClicked: sender ]

    addButtonClicked: sender [
        | id |
        id := store add:
            #{'name' -> 'New Contact'. 'email' -> ''. 'phone' -> ''. 'note' -> ''}.
        searchField setStringValue: ''.
        current := store find: id.
        self reload.
        ui window makeFirstResponder: nameField
    ]

    deleteButtonClicked: sender [
        current isNil ifTrue: [^ self].
        store remove: (current at: 'id').
        current := nil.
        self reload
    ]

    "--- search ---"

    searchFieldChanged: sender [ self reload ]

    windowClosed: sender [ store close ]
]

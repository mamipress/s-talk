NSObject subclass: FruitsController [
    "Owner of Fruits.stui.
     The loader makes the owner the table's data source and delegate."
    | table nameField priceField statusLabel rows |
    <protocol: NSTableViewDataSource>
    <protocol: NSTableViewDelegate>

    init [
        super init.
        rows := NSMutableArray new.
        rows add: #{'Name' -> 'Apple'. 'Price' -> 120}.
        rows add: #{'Name' -> 'Banana'. 'Price' -> 80}.
        rows add: #{'Name' -> 'Cherry'. 'Price' -> 300}.
        ^ self
    ]

    "NSTableViewDataSource:
     the column identifier is the column name ('Name' / 'Price')."
    numberOfRowsInTableView: aTableView [ ^ rows count ]
    tableView: aTableView objectValueForTableColumn: aColumn row: rowIndex [
        ^ (rows at: rowIndex) at: aColumn identifier
    ]

    "NSTableViewDelegate: cells are not edited in place,
     so a double click sends the doubleClick event."
    tableView: aTableView shouldEditTableColumn: aColumn row: rowIndex [ ^ false ]

    "Events of the TableView part."
    tableSelectionChanged: sender [
        | i |
        i := table selectedRow.
        statusLabel setStringValue: (i < 0
            ifTrue: ['No selection']
            ifFalse: ['Selected: ' , ((rows at: i) at: 'Name')])
    ]

    tableDoubleClick: sender [
        | i |
        i := table clickedRow.
        i < 0 ifTrue: [i := table selectedRow].
        i < 0 ifTrue: [^ self].
        statusLabel setStringValue: 'Double-clicked: ' , ((rows at: i) at: 'Name')
    ]

    addButtonClicked: sender [
        nameField stringValue isEmpty ifTrue: [^ self].
        rows add: #{'Name' -> nameField stringValue.
                    'Price' -> priceField integerValue}.
        table reloadData.
        nameField setStringValue: ''.
        priceField setStringValue: ''
    ]

    removeButtonClicked: sender [
        | i |
        i := table selectedRow.
        i < 0 ifTrue: [^ self].
        rows removeObjectAtIndex: i.
        table reloadData.
        table deselectAll: nil.
        self tableSelectionChanged: table
    ]

    rows [ ^ rows ]
]

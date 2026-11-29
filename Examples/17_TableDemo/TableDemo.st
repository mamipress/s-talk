NSObject subclass: TableDemo [
    "An NSTableView whose data source and delegate are written in Smalltalk.
     The method types come from the protocols
     (e.g. numberOfRowsInTableView: answers an NSInteger)."
    | window table rows |
    <protocol: NSTableViewDataSource>
    <protocol: NSTableViewDelegate>

    init [
        super init.
        rows := NSMutableArray new.
        #('Alpha' 'Bravo' 'Charlie' 'Delta' 'Echo' 'Foxtrot' 'Golf' 'Hotel')
            doWithIndex: [:name :i | rows add: (i + 1) printString , '. ' , name].
        ^ self
    ]

    open [
        | scroll column style |
        style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
        window := NSWindow alloc initWithContentRect: (240@240 extent: 320@260)
            styleMask: style backing: NSBackingStoreBuffered defer: false.
        window setTitle: 'Table Demo'.
        window setReleasedWhenClosed: false.
        column := NSTableColumn alloc initWithIdentifier: 'name'.
        column setTitle: 'Name'.
        column setWidth: 280.
        table := NSTableView alloc initWithFrame: (0@0 extent: 320@260).
        table addTableColumn: column.
        table setDataSource: self.
        table setDelegate: self.
        scroll := NSScrollView alloc initWithFrame: window contentView bounds.
        scroll setDocumentView: table.
        scroll setHasVerticalScroller: true.
        scroll setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable.
        window contentView addSubview: scroll.
        window makeKeyAndOrderFront: nil.
        ^ self
    ]

    "NSTableViewDataSource"
    numberOfRowsInTableView: aTableView [ ^ rows count ]
    tableView: aTableView objectValueForTableColumn: aColumn row: rowIndex [
        ^ rows objectAtIndex: rowIndex
    ]

    "NSTableViewDelegate"
    tableView: aTableView shouldSelectRow: rowIndex [ ^ rowIndex \\ 2 = 0 ]

    addRow: aString [ rows add: aString. table reloadData ]
    rows [ ^ rows ]
    table [ ^ table ]
    window [ ^ window ]
]

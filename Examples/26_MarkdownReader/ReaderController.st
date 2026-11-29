sys import: 'WebKit'.

NSObject subclass: ReaderController [
    "Owner of Reader.stui: a table of contents (or search results) on the left,
     the page in a web view on the right.
     The page is HTML made from Markdown by MarkdownConverter and put into page.html
     (the template next to this file). Clicks on links come back from the page's
     JavaScript as messages (WKScriptMessageHandler)."
    | ui folder rows mode current term pageTerm web lastMessage
      folderLabel searchField table statusLabel checkButton pageArea |
    <protocol: NSTableViewDataSource>
    <protocol: NSTableViewDelegate>
    <protocol: WKScriptMessageHandler>

    Directory := sys currentFile stringByDeletingLastPathComponent.

    ReaderController class >> directory [ ^ Directory ]
    ReaderController class >> open [ ^ self new openWindow ]

    openWindow [
        | configuration |
        rows := #().
        mode := 'contents'.
        ui := sys loadUI: (Directory stringByAppendingPathComponent: 'Reader.stui')
            owner: self.
        configuration := WKWebViewConfiguration new.
        configuration userContentController
            addScriptMessageHandler: self name: 'reader'.
        web := WKWebView alloc initWithFrame: pageArea bounds
            configuration: configuration.
        web setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable.
        pageArea addSubview: web.
        ui show.
        ^ self
    ]

    ui [ ^ ui ]
    window [ ^ ui window ]
    web [ ^ web ]
    folder [ ^ folder ]
    rows [ ^ rows ]
    current [ ^ current ]
    mode [ ^ mode ]
    lastMessage [ ^ lastMessage ]

    "--- choosing the folder ---"

    openButtonClicked: sender [
        | panel |
        panel := NSOpenPanel openPanel.
        panel setCanChooseDirectories: true.
        panel setCanChooseFiles: false.
        panel setMessage: 'Choose a folder of Markdown files'.
        panel runModal = NSModalResponseOK ifTrue: [self openFolder: panel URL path]
    ]

    openFolder: aPath [
        folder := MarkdownFolder on: aPath.
        folderLabel setStringValue: aPath lastPathComponent.
        folderLabel setToolTip: aPath.
        ui window setTitle: 'Markdown Reader — ' , aPath lastPathComponent.
        searchField setStringValue: ''.
        term := nil.
        current := nil.
        folder documents isEmpty ifTrue: [
            rows := #().
            table reloadData.
            statusLabel setStringValue: 'No .md files here'.
            ^ self].
        self show: folder documents first anchor: nil line: -1.
        self showContents
    ]

    "--- the left pane: contents, search results or check results ---"

    "Every document, and under the one being read its sections (## headings)."
    showContents [
        | list |
        mode := 'contents'.
        checkButton setTitle: 'Check Links'.
        list := NSMutableArray new.
        folder documents do: [:doc |
            list add: #{'label' -> doc title. 'document' -> doc}.
            doc == current ifTrue: [
                (doc headings select: [:h | (h at: 'level') = 2]) do: [:h |
                    list add: #{'label' -> ('      ' , (h at: 'title')).
                        'document' -> doc. 'anchor' -> (h at: 'id')}]]].
        rows := list.
        table reloadData.
        self selectCurrent.
        statusLabel setStringValue: folder documents size printString , ' files'
    ]

    selectCurrent [
        rows doWithIndex: [:row :i |
            ((row at: 'document') == current
                and: [(row at: 'anchor' ifAbsent: [nil]) isNil]) ifTrue: [
                table selectRowIndexes: (NSIndexSet indexSetWithIndex: i)
                    byExtendingSelection: false.
                table scrollRowToVisible: i.
                ^ self]]
    ]

    searchFieldChanged: sender [
        | text |
        folder isNil ifTrue: [^ self].
        text := searchField stringValue.
        text length < 2 ifTrue: [
            term := nil.
            mode = 'search' ifTrue: [self showContents].
            ^ self].
        term := text.
        mode := 'search'.
        checkButton setTitle: 'Check Links'.
        rows := (folder search: text) collect: [:r |
            #{'label' -> ((r at: 'document') name , '  ' , (r at: 'label')).
              'document' -> (r at: 'document'). 'line' -> (r at: 'line')}].
        table reloadData.
        table scrollRowToVisible: 0.
        statusLabel setStringValue:
            rows size printString , ' lines contain "' , text , '"'
    ]

    "Lists links and images whose files are missing;
     a second click goes back to the contents."
    checkButtonClicked: sender [
        folder isNil ifTrue: [^ self].
        mode = 'check' ifTrue: [^ self showContents].
        mode := 'check'.
        term := nil.
        searchField setStringValue: ''.
        checkButton setTitle: 'Contents'.
        rows := folder check collect: [:r |
            #{'label' -> ((r at: 'document') name , '  ' , (r at: 'label')).
              'document' -> (r at: 'document'). 'line' -> (r at: 'line')}].
        table reloadData.
        table scrollRowToVisible: 0.
        statusLabel setStringValue: (rows isEmpty
            ifTrue: ['All links and images are fine']
            ifFalse: [rows size printString , ' broken links or images'])
    ]

    numberOfRowsInTableView: aTable [ ^ rows size ]

    tableView: aTable objectValueForTableColumn: aColumn row: index [
        ^ (rows at: index) at: 'label'
    ]

    tableSelectionChanged: sender [
        | index row changed |
        index := table selectedRow.
        (index < 0 or: [index >= rows size]) ifTrue: [^ self].
        row := rows at: index.
        changed := ((row at: 'document') == current) not.
        self go: (row at: 'document')
            anchor: (row at: 'anchor' ifAbsent: [nil])
            line: (row at: 'line' ifAbsent: [-1]).
        (changed and: [mode = 'contents']) ifTrue: [self showContents]
    ]

    "--- the right pane ---"

    "Shows a place in a document: scrolls if the document is already on screen,
     otherwise makes its page."
    go: doc anchor: anchor line: line [
        (doc == current and: [pageTerm = (term ifNil: [''])])
            ifTrue: [web
                evaluateJavaScript:
                    'go(' , (self navAnchor: anchor line: line) , ')'
                completionHandler: nil]
            ifFalse: [self show: doc anchor: anchor line: line]
    ]

    "Fills the template and loads it.
     The page scrolls itself to the anchor or line once its images are in."
    show: doc anchor: anchor line: line [
        | page file template |
        current := doc.
        pageTerm := term ifNil: [''].
        template := Directory stringByAppendingPathComponent: 'page.html'.
        page := NSString stringWithContentsOfFile: template
            encoding: NSUTF8StringEncoding error: nil.
        page := page stringByReplacingOccurrencesOfString: '{{title}}'
            withString: (folder converter escape: doc title).
        page := page stringByReplacingOccurrencesOfString: '{{base}}'
            withString: (NSURL fileURLWithPath: folder path isDirectory: true)
                absoluteString.
        page := page stringByReplacingOccurrencesOfString: '{{nav}}'
            withString: (self navAnchor: anchor line: line).
        page := page stringByReplacingOccurrencesOfString: '{{body}}'
            withString: (doc renderWith: folder converter).
        file := NSTemporaryDirectory value
            stringByAppendingPathComponent: 'stalk-markdown-reader.html'.
        page writeToFile: file atomically: true
            encoding: NSUTF8StringEncoding error: nil.
        web loadFileURL: (NSURL fileURLWithPath: file)
            allowingReadAccessToURL: (NSURL fileURLWithPath: '/')
    ]

    "The request for the page's JavaScript, as JSON.
     < is written as < so the text cannot end the script element."
    navAnchor: anchor line: line [
        | data json |
        data := NSJSONSerialization
            dataWithJSONObject: #{'anchor' -> (anchor ifNil: ['']). 'line' -> line.
                                  'term' -> (term ifNil: [''])}
            options: 0 error: nil.
        json := NSString alloc initWithData: data encoding: NSUTF8StringEncoding.
        ^ json stringByReplacingOccurrencesOfString: '<' withString: '<'
    ]

    "--- messages from the page
         (page.html calls window.webkit.messageHandlers.reader.postMessage) ---"

    userContentController: controller didReceiveScriptMessage: message [
        | body |
        body := message body.
        lastMessage := body.
        (body hasPrefix: 'open:')
            ifTrue: [^ self follow: (body substringFromIndex: 5)].
        (body hasPrefix: 'external:') ifTrue: [
            NSWorkspace sharedWorkspace
                openURL: (NSURL URLWithString: (body substringFromIndex: 9))]
    ]

    "A link to another .md file of the folder opens it here."
    follow: href [
        | name doc |
        name := (href componentsSeparatedByString: '#') first
            stringByRemovingPercentEncoding.
        doc := folder documentNamed: name lastPathComponent.
        doc isNil
            ifTrue: [^ statusLabel setStringValue: 'Not in this folder: ' , href].
        self go: doc anchor: nil line: -1.
        mode = 'contents' ifTrue: [self showContents]
    ]
]

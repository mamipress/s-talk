NSDocument subclass: TextDocument [
    "An experiment for chapter 21.5: a plain-text document as a subclass of
     NSDocument. AppKit then does the bookkeeping that MemoController (chapter 20)
     does by hand: the edited mark, File > Save, the 'save changes?' sheet on close.
     The subclass only converts between text and bytes and makes the window."
    | text textView |
    <protocol: NSTextViewDelegate>

    init [
        super init.
        text := ''.
        ^ self
    ]

    text [ ^ text ]
    textView [ ^ textView ]

    "Do not keep versions or save automatically."
    TextDocument class >> autosavesInPlace [ ^ false ]

    "Saving: AppKit asks for the bytes and writes the file itself."
    dataOfType: typeName error: outError [
        ^ text dataUsingEncoding: NSUTF8StringEncoding
    ]

    "Opening: AppKit reads the file and hands over the bytes.
     Answering false means failure."
    readFromData: data ofType: typeName error: outError [
        | string |
        string := NSString alloc initWithData: data encoding: NSUTF8StringEncoding.
        string isNil ifTrue: [^ false].
        text := string.
        ^ true
    ]

    "Called once to build the window(s) of the document."
    makeWindowControllers [
        | window scroll |
        window := NSWindow alloc initWithContentRect: (260 @ 260 extent: 420 @ 240)
            styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
            backing: NSBackingStoreBuffered defer: false.
        scroll := NSScrollView alloc initWithFrame: window contentView bounds.
        scroll setHasVerticalScroller: true.
        scroll setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable.
        textView := NSTextView alloc initWithFrame: window contentView bounds.
        textView setAutoresizingMask: NSViewWidthSizable.
        textView setRichText: false.
        textView setFont: (NSFont systemFontOfSize: 14).
        textView setAllowsUndo: true.
        textView setString: text.
        textView setDelegate: self.
        scroll setDocumentView: textView.
        window contentView addSubview: scroll.
        self addWindowController: (NSWindowController alloc initWithWindow: window)
    ]

    "NSTextViewDelegate: keep the model in step with the text view.
     The edited mark needs no code here: the text view registers its undo steps
     with the document's undo manager, and the document counts them as changes."
    textDidChange: notification [
        text := textView string copy
    ]
]

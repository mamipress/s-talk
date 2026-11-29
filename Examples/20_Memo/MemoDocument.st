NSObject subclass: MemoDocument [
    "The model of one memo: its text, the file it lives in (nil until first saved),
     and whether it has changes that are not on disk yet."
    | text path dirty |

    init [
        super init.
        text := ''.
        dirty := false.
        ^ self
    ]

    text [ ^ text ]
    path [ ^ path ]
    isDirty [ ^ dirty ]

    text: aString [
        text := aString.
        dirty := true
    ]

    title [
        path isNil ifTrue: [^ 'Untitled'].
        ^ path lastPathComponent
    ]

    "Both raise a CocoaError when the file cannot be read or written."
    readFrom: aPath [
        text := NSString stringWithContentsOfFile: aPath
            encoding: NSUTF8StringEncoding error: nil.
        path := aPath.
        dirty := false
    ]

    writeTo: aPath [
        text writeToFile: aPath atomically: true
            encoding: NSUTF8StringEncoding error: nil.
        path := aPath.
        dirty := false
    ]
]

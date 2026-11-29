NSObject subclass: Notebook [
    "The document: a list of notes kept in one JSON file.
       { ""format"": 1,
         ""notes"": [ { ""title"": …, ""body"": …, ""modified"": … }, … ] }
     path is nil until the notebook is saved for the first time."
    | notes path dirty |

    init [
        super init.
        notes := NSMutableArray new.
        notes add: Note new.
        dirty := false.
        ^ self
    ]

    notes [ ^ notes ]
    path [ ^ path ]
    isDirty [ ^ dirty ]
    markDirty [ dirty := true ]

    title [
        path isNil ifTrue: [^ 'Untitled'].
        ^ path lastPathComponent
    ]

    asJSONObject [
        ^ #{'format' -> 1. 'notes' -> (notes collect: [:each | each asJSONObject])}
    ]

    "Both raise an Error (a CocoaError for file and JSON problems)
     and leave the notebook unchanged."
    readFrom: aPath [
        | data object loaded |
        data := NSData dataWithContentsOfFile: aPath options: 0 error: nil.
        object := NSJSONSerialization JSONObjectWithData: data
            options: 0 error: nil.
        ((object isKindOfClass: NSDictionary)
                and: [(object objectForKey: 'format') = 1])
            ifFalse: [^ Error new signal: 'This file is not a MemoPlus notebook.'].
        loaded := NSMutableArray new.
        ((object objectForKey: 'notes') ifNil: [#()])
            do: [:each | loaded add: (Note fromJSONObject: each)].
        notes := loaded.
        path := aPath.
        dirty := false
    ]

    writeTo: aPath [
        | data |
        data := NSJSONSerialization dataWithJSONObject: self asJSONObject
            options: NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
            error: nil.
        data writeToFile: aPath options: NSDataWritingAtomic error: nil.
        path := aPath.
        dirty := false
    ]
]

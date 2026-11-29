NSObject subclass: Note [
    "One memo in a notebook: a title, a body and the time of the last change."
    | title body modified |

    "JSON has no date type, so the date is written as text
     like 2026-11-27T13:06:26Z (ISO 8601)."
    ISOFormatter := NSISO8601DateFormatter new.
    ListFormatter := NSDateFormatter new setDateFormat: 'MM/dd HH:mm'; yourself.

    Note class >> title: aTitle body: aBody [
        ^ self new setTitle: aTitle body: aBody modified: NSDate date
    ]

    "Missing or broken entries fall back to defaults instead of failing."
    Note class >> fromJSONObject: aDictionary [
        | date |
        date := ISOFormatter dateFromString:
            ((aDictionary objectForKey: 'modified') ifNil: ['']).
        ^ self new
            setTitle: ((aDictionary objectForKey: 'title') ifNil: ['Untitled'])
            body: ((aDictionary objectForKey: 'body') ifNil: [''])
            modified: (date ifNil: [NSDate date])
    ]

    init [
        super init.
        title := 'New Memo'.
        body := ''.
        modified := NSDate date.
        ^ self
    ]

    setTitle: aTitle body: aBody modified: aDate [
        title := aTitle.
        body := aBody.
        modified := aDate
    ]

    title [ ^ title ]
    body [ ^ body ]
    modified [ ^ modified ]

    title: aString [
        title := aString.
        modified := NSDate date
    ]

    body: aString [
        body := aString.
        modified := NSDate date
    ]

    modifiedString [ ^ ListFormatter stringFromDate: modified ]

    asJSONObject [
        ^ #{'title' -> title. 'body' -> body.
            'modified' -> (ISOFormatter stringFromDate: modified)}
    ]
]

NSObject subclass: MarkdownDocument [
    "One .md file: its text, and (made on first use) its HTML and headings."
    | path text title html headings |

    MarkdownDocument class >> path: aPath [ ^ self new setPath: aPath ]

    setPath: aPath [
        path := aPath.
        text := NSString stringWithContentsOfFile: aPath
            encoding: NSUTF8StringEncoding error: nil.
        ^ self
    ]

    path [ ^ path ]
    name [ ^ path lastPathComponent ]
    text [ ^ text ]
    lines [ ^ text componentsSeparatedByString: '
' ]

    "The first # heading, or the file name."
    title [
        title isNil ifTrue: [
            title := self name.
            self lines do: [:line |
                (line hasPrefix: '# ') ifTrue: [
                    title := (line substringFromIndex: 2)
                        stringByReplacingOccurrencesOfString: '`' withString: ''.
                    ^ title]]].
        ^ title
    ]

    renderWith: converter [
        html isNil ifTrue: [
            html := converter convert: text.
            headings := converter headings].
        ^ html
    ]

    headings [ ^ headings ifNil: [#()] ]
]

NSObject subclass: MarkdownFolder [
    "The .md files of one directory, in file-name order,
     with searching and link checking over all of them."
    | path documents converter |

    MarkdownFolder class >> on: aPath [ ^ self new setPath: aPath ]

    setPath: aPath [
        | names |
        path := aPath.
        converter := MarkdownConverter new.
        names := (NSFileManager defaultManager
                contentsOfDirectoryAtPath: aPath error: nil)
            select: [:name | name pathExtension lowercaseString = 'md'].
        names := names sortedArrayUsingSelector: #localizedStandardCompare:.
        documents := names collect: [:name |
            MarkdownDocument path: (aPath stringByAppendingPathComponent: name)].
        ^ self
    ]

    path [ ^ path ]
    documents [ ^ documents ]
    converter [ ^ converter ]

    documentNamed: name [ ^ documents detect: [:d | d name = name] ifNone: [nil] ]

    "Lines containing the text, ignoring case:
     dictionaries with the keys document, line and label.
     A document is scanned line by line only if it contains the text at all."
    search: term [
        | results |
        results := NSMutableArray new.
        documents do: [:doc | | found |
            found := doc text rangeOfString: term options: NSCaseInsensitiveSearch.
            found length > 0 ifTrue: [
                doc lines doWithIndex: [:line :i |
                    found := line rangeOfString: term
                        options: NSCaseInsensitiveSearch.
                    (found length > 0 and: [results size < 500]) ifTrue: [
                        results add: #{'document' -> doc. 'line' -> i.
                            'label' -> (self snippet: line around: term)}]]]].
        ^ results
    ]

    snippet: line around: term [
        | s start |
        s := line stringByTrimmingCharactersInSet:
            NSCharacterSet whitespaceCharacterSet.
        start := (s rangeOfString: term options: NSCaseInsensitiveSearch) location.
        (s length > 70 and: [start > 30])
            ifTrue: [s := '…' , (s substringFromIndex: start - 20)].
        ^ s length > 90 ifTrue: [(s substringToIndex: 90) , '…'] ifFalse: [s]
    ]

    "Links and images that point at files which do not exist
     (code blocks and `code` are skipped).
     Answers dictionaries like those of search:."
    check [
        | results linkRe srcRe codeRe inFence plain |
        results := NSMutableArray new.
        linkRe := converter re: '\]\(([^)\s#]+)(#[^)]*)?\)'.
        srcRe := converter re: 'src="([^"]+)"'.
        codeRe := converter re: '`[^`]*`'.
        documents do: [:doc |
            inFence := false.
            doc lines doWithIndex: [:line :i |
                (line hasPrefix: '```')
                    ifTrue: [inFence := inFence not]
                    ifFalse: [
                        (inFence not and: [(line rangeOfString: '](') length > 0
                            or: [(line rangeOfString: 'src="') length > 0]])
                        ifTrue: [
                            plain := codeRe stringByReplacingMatchesInString: line
                                options: 0 range: {0. line length} withTemplate: ''.
                            {linkRe. srcRe} do: [:regex |
                                (regex matchesInString: plain options: 0
                                    range: {0. plain length})
                                do: [:m |
                                    self
                                        check: (plain substringWithRange:
                                            (m rangeAtIndex: 1))
                                        in: doc line: i into: results]]]]]].
        ^ results
    ]

    check: target in: doc line: i into: results [
        | file |
        ((target hasPrefix: 'http:') or: [(target hasPrefix: 'https:')
            or: [target hasPrefix: 'mailto:']]) ifTrue: [^ self].
        file := doc path stringByDeletingLastPathComponent
            stringByAppendingPathComponent: target stringByRemovingPercentEncoding.
        (NSFileManager defaultManager fileExistsAtPath: file) ifFalse: [
            results add: #{'document' -> doc. 'line' -> i.
                'label' -> ('missing: ' , target)}]
    ]
]

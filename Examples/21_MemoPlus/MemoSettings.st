NSObject subclass: MemoSettings [
    "Preferences kept in NSUserDefaults (compare localStorage). Only class methods.
     Every key starts with 'STalkMemoPlus.' so that it cannot clash with the keys
     of the host application."

    MemoSettings class >> defaults [ ^ NSUserDefaults standardUserDefaults ]
    MemoSettings class >> key: aName [ ^ 'STalkMemoPlus.' , aName ]

    "--- recent documents: an array of paths, newest first ---"

    MemoSettings class >> recentPaths [
        ^ (self defaults stringArrayForKey: (self key: 'recentPaths')) ifNil: [#()]
    ]

    MemoSettings class >> noteRecent: aPath [
        | list |
        list := NSMutableArray arrayWithArray: self recentPaths.
        list removeObject: aPath.
        list insertObject: aPath atIndex: 0.
        [list count > 5] whileTrue: [list removeLastObject].
        self defaults setObject: list forKey: (self key: 'recentPaths')
    ]

    MemoSettings class >> forgetRecent: aPath [
        | list |
        list := NSMutableArray arrayWithArray: self recentPaths.
        list removeObject: aPath.
        self defaults setObject: list forKey: (self key: 'recentPaths')
    ]

    "--- text size of the body ---"

    MemoSettings class >> fontSize [
        ^ (self defaults objectForKey: (self key: 'fontSize')) ifNil: [14]
    ]

    MemoSettings class >> fontSize: aNumber [
        self defaults setObject: aNumber forKey: (self key: 'fontSize')
    ]

    "Removes everything this class has stored."
    MemoSettings class >> reset [
        self defaults removeObjectForKey: (self key: 'recentPaths').
        self defaults removeObjectForKey: (self key: 'fontSize')
    ]
]

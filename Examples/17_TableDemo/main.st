"Table demo: open this directory in STalkApp."
(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'The table demo needs AppKit: open Examples/17_TableDemo in STalkApp']
    ifFalse: [Smalltalk at: #TheTable put: TableDemo new open].

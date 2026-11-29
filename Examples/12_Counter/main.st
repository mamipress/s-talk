"Counter example. Open this directory in STalkApp
 (File ▸ Open Project…, or `STalkApp Examples/12_Counter`).
 main.st is loaded last, after the class files."

(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'The Counter example needs AppKit: open Examples/12_Counter in STalkApp']
    ifFalse: [Smalltalk at: #TheCounter put: CounterController new open].

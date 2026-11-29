"Counter with a -1 button (exercise of chapter 12).
 Open this directory in STalkApp."

(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'This example needs AppKit: open Examples/12_CounterExercise in STalkApp']
    ifFalse: [Smalltalk at: #TheCounter put: CounterController new open].

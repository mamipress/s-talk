"CounterUI with a stepper that changes the increment (exercise of chapter 14).
 Open this directory as a project in STalkApp."

(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'This example needs AppKit: open Examples/14_CounterUIExercise in STalkApp']
    ifFalse: [(sys loadUI: 'Counter.stui' owner: CounterController new) show].

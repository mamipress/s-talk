"Debugger tour (chapter 22). Open this directory in STalkApp (File ▸ Open Project…, or `STalkApp Examples/22_DebuggerTour`).
 Loading raises no error: the bug is met when the Total button is pressed (or `TheTour order total` is evaluated).
 main.st is loaded last, after the class files."

(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr: 'The debugger tour needs the IDE: open Examples/22_DebuggerTour in STalkApp']
    ifFalse: [Smalltalk at: #TheTour put: TourController new open].

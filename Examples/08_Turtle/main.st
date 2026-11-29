"Turtle graphics (the special chapter after chapter 8).
 Open this directory in STalkApp:
     STalkApp Examples/08_Turtle
 Then talk to the turtle from a Workspace:   turtle go: 100; turn: 90.
 Every picture of the chapter is a method in figures.st:   turtle spiral."

(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'The Turtle example needs AppKit: open Examples/08_Turtle in STalkApp']
    ifFalse: [
        Smalltalk at: #turtle put: Turtle new.
        Smalltalk at: #TheTurtleCanvas
            put: (TurtleCanvas openOn: (Smalltalk at: #turtle) title: 'Turtle')].

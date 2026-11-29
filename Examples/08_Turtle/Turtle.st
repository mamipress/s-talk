NSObject subclass: Turtle [
    "A turtle that walks on a plane and records the lines it draws in `segments`.
     It does not paint: a TurtleCanvas shows what the turtle has recorded.
     The centre is 0@0, y grows upwards.
     Heading 0 is up; positive angles turn right (clockwise)."
    | position heading penIsDown width color segments visible |

    init [
        super init.
        position := 0 @ 0.
        heading := 0.
        penIsDown := true.
        width := 1.
        color := NSColor blackColor.
        segments := NSMutableArray new.
        visible := true.
        ^ self
    ]

    "--- state ---"
    position [ ^ position ]
    heading [ ^ heading ]
    isPenDown [ ^ penIsDown ]
    width [ ^ width ]
    color [ ^ color ]
    segments [ ^ segments ]
    isVisible [ ^ visible ]

    "--- moving ---"
    go: distance [
        | angle |
        angle := heading * 3.141592653589793 / 180.
        self goto: (position x + (distance * angle sin))
            @ (position y + (distance * angle cos))
    ]

    back: distance [ self go: distance negated ]

    goto: aPoint [
        penIsDown ifTrue: [
            segments add: (Segment from: position to: aPoint
                color: color width: width)].
        position := aPoint
    ]

    "Moves without drawing; the pen is down afterwards."
    jumpTo: aPoint [ self penUp; goto: aPoint; penDown ]

    turn: degrees [ heading := heading + degrees \\ 360 ]
    right: degrees [ self turn: degrees ]
    left: degrees [ self turn: degrees negated ]
    heading: degrees [ heading := degrees \\ 360 ]

    "--- pen ---"
    penUp [ penIsDown := false ]
    penDown [ penIsDown := true ]
    width: aNumber [ width := aNumber ]
    color: aColor [ color := aColor ]

    "--- starting over ---"
    home [ position := 0 @ 0. heading := 0 ]
    erase [ segments removeAll ]
    reset [ self erase; home; penDown; width: 1; color: NSColor blackColor; show ]

    "--- the turtle marker ---"
    hide [ visible := false ]
    show [ visible := true ]

    description [
        ^ 'Turtle(' , position x rounded printString
            , '@' , position y rounded printString
            , ' heading ' , heading rounded printString , ')'
    ]
]

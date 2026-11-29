"The figures of the special chapter 'Turtle graphics'.
 First the building blocks the chapter writes one by one,
 then one method per picture of the chapter.
 A picture starts from a clean sheet, so one line draws it:
     turtle spiral.   turtle snowflake."

Turtle extend [

    "--- building blocks ---"

    "A regular polygon: `sides` edges of `length`, turning right."
    polygon: sides length: length [
        sides timesRepeat: [self go: length; turn: 360 / sides]
    ]

    "A shape is a block that takes a turtle."
    draw: shape [ shape value: self ]

    "The shape n times, turning between them so that the turtle ends
     where it began."
    draw: shape times: n [
        n timesRepeat: [shape value: self. self turn: 360 / n]
    ]

    "A tree: a trunk, then two smaller trees. Ends where it began."
    tree: size [
        size < 5 ifTrue: [^ self].
        self go: size.
        self turn: -25.
        self tree: size * 0.7.
        self turn: 50.
        self tree: size * 0.7.
        self turn: -25.
        self penUp; back: size; penDown
    ]

    "The Koch curve: a line whose middle third is replaced by a bump,
     `depth` times over."
    koch: length depth: depth [
        depth = 0 ifTrue: [^ self go: length].
        self koch: length / 3 depth: depth - 1.
        self turn: -60.
        self koch: length / 3 depth: depth - 1.
        self turn: 120.
        self koch: length / 3 depth: depth - 1.
        self turn: -60.
        self koch: length / 3 depth: depth - 1
    ]

    "--- the pictures of the chapter ---"

    "T.3  The spiral of the Smalltalk-72 demo:
          for i ← 1 to 50 do (☺ go i * 4 turn 89)"
    spiral [
        self reset; width: 4.
        1 to: 50 do: [:i | self go: i * 4; turn: 89]
    ]

    "T.5  Polygons with 3 to 8 sides on one edge."
    polygons [
        self reset; jumpTo: -108 @ -45.
        3 to: 8 do: [:n | self polygon: n length: 90]
    ]

    "T.5  One square, 36 times."
    rotatedSquares [
        | square |
        square := [:t | 4 timesRepeat: [t go: 110; turn: 90]].
        self reset; draw: square times: 36
    ]

    "T.6  A spiral whose colour comes from an array, in turn."
    colorSpiral [
        | colors |
        colors := {NSColor systemRedColor. NSColor systemOrangeColor.
                   NSColor systemYellowColor. NSColor systemGreenColor.
                   NSColor systemBlueColor. NSColor systemPurpleColor}.
        self reset; width: 2.
        0 to: 119 do: [:i |
            self color: (colors at: i \\ colors size); go: i * 1.7; turn: 61]
    ]

    "T.6  Shapes kept in a dictionary and drawn by name."
    shapeRow [
        | shapes |
        shapes := #{'triangle' -> [:t | t polygon: 3 length: 70].
                    'square' -> [:t | t polygon: 4 length: 60].
                    'star' -> [:t | 5 timesRepeat: [t go: 80; turn: 144]].
                    'circle' -> [:t | t polygon: 36 length: 6]}.
        self reset; width: 2.
        #('triangle' 'square' 'star' 'circle') doWithIndex: [:name :i |
            self jumpTo: (i * 105 - 190) @ -30; heading: 0.
            self draw: (shapes at: name)]
    ]

    "T.7  A tree."
    tree [
        self reset; jumpTo: 0 @ -190; color: NSColor systemBrownColor.
        self tree: 115
    ]

    "T.7  The Koch curve at depth 0, 1, 2 and 3."
    kochSteps [
        self reset.
        0 to: 3 do: [:depth |
            self jumpTo: -180 @ (150 - (depth * 110)); heading: 90.
            self koch: 360 depth: depth]
    ]

    "T.7  Three Koch curves make a snowflake."
    snowflake [
        self reset; color: NSColor systemBlueColor; jumpTo: -165 @ 95; heading: 90.
        3 timesRepeat: [self koch: 330 depth: 4; turn: 120]
    ]

    "T.9  A five-pointed star."
    star [
        self reset; width: 3; jumpTo: -105 @ -35; heading: 72.
        5 timesRepeat: [self go: 220; turn: 144]
    ]

    "T.9  Circles in a circle."
    flower [
        self reset.
        24 timesRepeat: [
            36 timesRepeat: [self go: 12; turn: 10].
            self turn: 15]
    ]
]

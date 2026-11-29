NSObject subclass: TurtleCanvas [
    "Shows what a turtle has recorded: its segments, and a triangle for the turtle
     itself. The origin is the centre of the window, y grows upwards.
     The canvas looks at its turtle 30 times a second and paints a new picture when
     something has changed, so the turtle needs to know nothing about drawing.
     (Drawing with NSBezierPath: chapter 18.)"
    | turtle window view seen timer |
    "Where the next window goes, so that windows do not cover each other."
    Corner := 0 @ 0.

    "Opens a window that shows aTurtle. Answers the canvas."
    TurtleCanvas class >> openOn: aTurtle title: aString [
        ^ self new turtle: aTurtle; openTitled: aString; yourself
    ]

    openTitled: aString [
        | style |
        style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
        window := NSWindow alloc initWithContentRect: (560 @ 240 extent: 440 @ 440)
            styleMask: style backing: NSBackingStoreBuffered defer: false.
        window setTitle: aString.
        window setReleasedWhenClosed: false.
        view := NSImageView alloc initWithFrame: (0 @ 0 extent: 440 @ 440).
        view setImageScaling: NSImageScaleNone.
        window setContentView: view.
        Corner := window cascadeTopLeftFromPoint: Corner.
        window makeKeyAndOrderFront: nil.
        timer := NSTimer timerWithTimeInterval: 1 / 30 repeats: true
            block: [:t | self check].
        NSRunLoop currentRunLoop addTimer: timer forMode: NSRunLoopCommonModes
    ]

    turtle [ ^ turtle ]
    turtle: aTurtle [ turtle := aTurtle. seen := nil ]
    window [ ^ window ]

    "What the turtle answers, or a default when it cannot answer yet
     (a turtle class under construction)."
    ask: selector default: value [
        ^ (turtle respondsTo: selector)
            ifTrue: [(turtle perform: selector) ifNil: [value]]
            ifFalse: [value]
    ]

    segments [ ^ self ask: #segments default: #() ]

    "Paints a new picture when the turtle (or the size of the window) is not what
     it was at the last check."
    check [
        | now |
        now := [{view bounds size. self segments size.
                 self segments isEmpty ifFalse: [self segments last].
                 turtle position. turtle heading.
                 self ask: #isPenDown default: true. self ask: #color default: nil.
                 self ask: #isVisible default: true}]
            on: Error do: [:e | e messageText].
        now = seen ifFalse: [seen := now. self refresh]
    ]

    "The picture is an image that draws itself with `paint:` whenever the window
     needs it."
    refresh [
        view setImage: (NSImage imageWithSize: view bounds size flipped: false
            drawingHandler: [:rect |
                self paint: rect.
                true])
    ]

    paint: rect [
        | move problem |
        NSColor whiteColor setFill.
        NSBezierPath fillRect: rect.
        NSGraphicsContext saveGraphicsState.
        move := NSAffineTransform transform.
        move translateXBy: rect width / 2 yBy: rect height / 2.
        move concat.
        [self paintSegments. self paintTurtle]
            on: Error do: [:e | problem := e messageText].
        NSGraphicsContext restoreGraphicsState.
        "A turtle that cannot be painted (a class under construction) gets its error
         shown instead."
        problem ifNotNil: [
            problem
                drawInRect: (12 @ 12 extent: (rect width - 24) @ (rect height - 24))
                withAttributes:
                    #{NSForegroundColorAttributeName -> NSColor systemRedColor}]
    ]

    "Consecutive segments of one colour and width become one path:
     far fewer drawing calls."
    paintSegments [
        | path color width end |
        self segments do: [:s |
            (path isNil or: [s color ~= color or: [s width ~= width]]) ifTrue: [
                path ifNotNil: [path stroke].
                color := s color.
                width := s width.
                color setStroke.
                path := NSBezierPath bezierPath.
                path setLineWidth: width;
                    setLineCapStyle: NSLineCapStyleRound;
                    setLineJoinStyle: NSLineJoinStyleRound.
                end := nil].
            s from = end ifFalse: [path moveToPoint: s from].
            path lineToPoint: s to.
            end := s to].
        path ifNotNil: [path stroke]
    ]

    "A triangle at the turtle's position, pointing along its heading:
     filled with the pen colour while the pen is down, hollow while it is up."
    paintTurtle [
        | place path |
        (self ask: #isVisible default: true) ifFalse: [^ self].
        place := NSAffineTransform transform.
        place translateXBy: turtle position x yBy: turtle position y.
        place rotateByDegrees: turtle heading negated.
        path := NSBezierPath bezierPath.
        path moveToPoint: 0 @ 12; lineToPoint: 7 @ -7; lineToPoint: 0 @ -3;
            lineToPoint: -7 @ -7; closePath.
        path := place transformBezierPath: path.
        (self ask: #isPenDown default: true) ifTrue: [
            ((self ask: #color default: NSColor blackColor)
                colorWithAlphaComponent: 0.5) setFill.
            path fill].
        NSColor systemGreenColor setStroke.
        path setLineWidth: 2; setLineJoinStyle: NSLineJoinStyleRound; stroke
    ]
]

NSView subclass: DrawView [
    "Solutions to the exercises of chapter 18, based on Examples/18_DrawDemo:
     other colours, lines between the dots, and a right click that clears the view."
    | color dotColor dots |

    initWithFrame: frame [
        super initWithFrame: frame.
        color := NSColor systemIndigoColor.
        dotColor := NSColor systemYellowColor.
        dots := NSMutableArray new.
        ^ self
    ]

    drawRect: dirtyRect [
        | path |
        color setFill.
        NSBezierPath fillRect: self bounds.
        "Exercise 2: one path through all the dots,
         drawn before the dots so that they stay on top."
        dots isEmpty ifFalse: [
            path := NSBezierPath bezierPath.
            path setLineWidth: 2.
            dots doWithIndex: [:p :i |
                i = 0 ifTrue: [path moveToPoint: p] ifFalse: [path lineToPoint: p]].
            NSColor whiteColor setStroke.
            path stroke].
        dotColor setFill.
        dots do: [:p |
            (NSBezierPath bezierPathWithOvalInRect:
                ((p x - 6) @ (p y - 6) extent: 12 @ 12)) fill]
    ]

    mouseDown: event [
        dots add: (self convertPoint: event locationInWindow fromView: nil).
        self setNeedsDisplay: true
    ]

    "Bonus: the right mouse button clears the view."
    rightMouseDown: event [ self clear ]

    acceptsFirstMouse: event [ ^ true ]

    color: aColor [ color := aColor. self setNeedsDisplay: true ]
    dotColor: aColor [ dotColor := aColor. self setNeedsDisplay: true ]
    clear [ dots removeAllObjects. self setNeedsDisplay: true ]
    dots [ ^ dots ]
]

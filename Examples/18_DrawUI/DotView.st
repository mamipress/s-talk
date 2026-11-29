NSView subclass: DotView [
    "A view that draws itself: a coloured background and a dot for every click.
     Draw.stui places it with a CustomView part whose class is DotView."
    | color dots |

    initWithFrame: frame [
        super initWithFrame: frame.
        color := NSColor systemTealColor.
        dots := NSMutableArray new.
        ^ self
    ]

    drawRect: dirtyRect [
        color setFill.
        NSBezierPath fillRect: self bounds.
        NSColor whiteColor setFill.
        dots do: [:p |
            (NSBezierPath bezierPathWithOvalInRect:
                ((p x - 6) @ (p y - 6) extent: 12 @ 12)) fill]
    ]

    mouseDown: event [
        dots add: (self convertPoint: event locationInWindow fromView: nil).
        self setNeedsDisplay: true
    ]

    acceptsFirstMouse: event [ ^ true ]

    color: aColor [ color := aColor. self setNeedsDisplay: true ]
    clear [ dots removeAllObjects. self setNeedsDisplay: true ]
    removeLast [
        dots isEmpty ifFalse: [dots removeLastObject].
        self setNeedsDisplay: true
    ]
    dots [ ^ dots ]
]

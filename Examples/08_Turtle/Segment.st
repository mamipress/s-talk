NSObject subclass: Segment [
    "One straight line drawn by a turtle: two end points, a colour and a width."
    | from to color width |

    Segment class >> from: a to: b color: aColor width: w [
        ^ self new setFrom: a to: b color: aColor width: w
    ]

    setFrom: a to: b color: aColor width: w [
        from := a. to := b. color := aColor. width := w
    ]

    from [ ^ from ]
    to [ ^ to ]
    color [ ^ color ]
    width [ ^ width ]

    length [
        | dx dy |
        dx := to x - from x.
        dy := to y - from y.
        ^ ((dx * dx) + (dy * dy)) sqrt
    ]

    "Whole numbers are enough to tell segments apart when printed."
    description [
        ^ 'Segment(' , from x rounded printString , '@' , from y rounded printString
            , ' -> ' , to x rounded printString , '@' , to y rounded printString
            , ')'
    ]
]

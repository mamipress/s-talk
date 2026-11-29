"Chapter 8: the Counter class and its subclass."

NSObject subclass: Counter [
    "A counter that goes up by a step."
    | count step |
    Created := 0.                      "class variable: how many counters were made"

    Counter class >> startingAt: n [ ^ self new setCount: n ]
    Counter class >> created [ ^ Created ]

    init [
        super init.
        count := 0.
        step := 1.
        Created := Created + 1.
        ^ self
    ]

    increment [ count := count + step ]
    reset [ count := 0 ]
    count [ ^ count ]
    setCount: n [ count := n ]
    add: n [ count := count + n ]
    add: n times: k [ count := count + (n * k) ]
    + other [ ^ count + other count ]
    isZero [ ^ count = 0 ]
    description [ ^ 'Counter(' , count printString , ')' ]
]

Counter subclass: Fast [
    "A counter that goes up by ten."
    init [
        super init.
        step := 10.
        ^ self
    ]
    description [ ^ 'Fast ' , super description ]
]

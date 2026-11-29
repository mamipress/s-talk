NSObject subclass: CounterController [
    "Owner of Counter.stui: outlets are instance variables, actions are methods."
    | countLabel count |

    incrementButtonClicked: sender [
        count := (count ifNil: [0]) + 1.
        countLabel setStringValue: count printString
    ]

    resetButtonClicked: sender [
        count := 0.
        countLabel setStringValue: '0'
    ]

    count [ ^ count ifNil: [0] ]
]

NSObject subclass: CounterController [
    "Owner of Counter.stui with a stepper that changes the increment
     (exercise of chapter 14)."
    | countLabel stepLabel count step |

    incrementButtonClicked: sender [
        count := self count + self step.
        countLabel setStringValue: count printString
    ]

    resetButtonClicked: sender [
        count := 0.
        countLabel setStringValue: '0'
    ]

    stepStepperClicked: sender [
        step := sender integerValue.
        stepLabel setStringValue: 'Step: ' , step printString
    ]

    count [ ^ count ifNil: [0] ]
    step [ ^ step ifNil: [1] ]
]

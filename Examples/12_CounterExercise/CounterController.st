NSObject subclass: CounterController [
    "Counter with a -1 button: the answer to the exercise of chapter 12
     (see Examples/12_Counter)."
    | window label count |

    init [
        super init.
        count := 0.
        ^ self
    ]

    open [
        | plus minus style |
        style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
        window := NSWindow alloc initWithContentRect: (200@300 extent: 280@140)
            styleMask: style backing: NSBackingStoreBuffered defer: false.
        window setTitle: 'Counter'.
        window setReleasedWhenClosed: false.
        label := NSTextField labelWithString: '0'.
        label setFrame: (20@76 extent: 240@36).
        label setFont: (NSFont monospacedDigitSystemFontOfSize: 28
            weight: NSFontWeightRegular).
        plus := NSButton buttonWithTitle: '+1' target: self action: #increment:.
        plus setFrame: (20@24 extent: 100@32).
        minus := NSButton buttonWithTitle: '−1' target: self action: #decrement:.
        minus setFrame: (140@24 extent: 100@32).
        window contentView addSubview: label.
        window contentView addSubview: plus.
        window contentView addSubview: minus.
        window makeKeyAndOrderFront: nil.
        ^ self
    ]

    increment: sender [
        count := count + self step.
        self update
    ]

    decrement: sender [
        count := count - self step.
        self update
    ]

    update [ label setStringValue: count printString ]

    step [ ^ 1 ]

    count [ ^ count ]
    label [ ^ label ]
    window [ ^ window ]
    buttonTitled: title [
        ^ window contentView subviews
            detect: [:v | (v isKindOfClass: NSButton) and: [v title = title]]
    ]
]

NSObject subclass: CounterController [
    "Counter: a window with a label and a button, built in code.
     The button's action is a Smalltalk method;
     edit #step and Accept (⌘S) to change it live."
    | window label count |

    init [
        super init.
        count := 0.
        ^ self
    ]

    open [
        | button style |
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
        button := NSButton buttonWithTitle: '+1' target: self action: #increment:.
        button setFrame: (20@24 extent: 100@32).
        window contentView addSubview: label.
        window contentView addSubview: button.
        window makeKeyAndOrderFront: nil.
        ^ self
    ]

    increment: sender [
        count := count + self step.
        label setStringValue: count printString
    ]

    step [ ^ 1 ]

    count [ ^ count ]
    label [ ^ label ]
    window [ ^ window ]
    button [
        ^ window contentView subviews detect: [:v | v isKindOfClass: NSButton]
    ]
]

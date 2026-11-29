NSObject subclass: Greeter [
    "Greeter: makes a greeting for a name."
    | greeting |

    init [
        super init.
        greeting := 'Hello'.
        ^ self
    ]

    greeting: aString [ greeting := aString ]

    greet: name [ ^ greeting , ', ' , name , '!' ]
]

Transcript showCr: 'Greeter.st was loaded'.

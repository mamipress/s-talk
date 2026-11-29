Turtle subclass: RainbowTurtle [
    "A turtle that changes the colour of its pen a little with every step."
    | hue |

    init [
        super init.
        hue := 0.
        ^ self
    ]

    go: distance [
        hue := hue + 0.01 \\ 1.
        self color: (NSColor colorWithHue: hue saturation: 0.9
            brightness: 0.9 alpha: 1).
        super go: distance
    ]
]

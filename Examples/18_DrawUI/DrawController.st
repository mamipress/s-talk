NSObject subclass: DrawController [
    "Owner of Draw.stui: the outlet canvas is the DotView."
    | canvas colorPopup |

    colorChanged: sender [
        | colors |
        colors := {NSColor systemTealColor. NSColor systemIndigoColor.
                   NSColor systemOrangeColor}.
        canvas color: (colors at: colorPopup indexOfSelectedItem)
    ]

    undoButtonClicked: sender [ canvas removeLast ]
    clearButtonClicked: sender [ canvas clear ]
]

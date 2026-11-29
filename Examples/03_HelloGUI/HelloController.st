NSObject subclass: HelloController [
    "Owner of Hello.stui: outlets are instance variables, actions are methods."
    | greetingLabel |

    greetButtonClicked: sender [
        greetingLabel setStringValue: 'こんにちは、s-talk!'
    ]

    buttonClicked: sender [
        "Action of button (Button) in Hello.stui."
    ]
]

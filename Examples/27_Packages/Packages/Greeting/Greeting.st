"A tiny package. Package files are definitions only: classes and extensions.
 Top-level statements in a package are not run, so there are none here."

NSObject subclass: GRGreeter [
    | language |

    Words := #{ 'en' -> 'Hello'. 'ja' -> 'こんにちは'. 'fr' -> 'Bonjour' }.

    GRGreeter class >> language: aString [ ^ self new setLanguage: aString ]
    GRGreeter class >> languages [ ^ Words keys sortedArrayUsingSelector: #compare: ]

    setLanguage: aString [ language := aString ]

    greet: aName [
        ^ (Words at: language ifAbsent: [ 'Hello' ]), ', ', aName, '!'
    ]
]

NSString extend [
    gr_shout [ ^ self uppercaseString, '!' ]
]

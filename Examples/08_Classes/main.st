"Chapter 8 example. Run with:  stalk Examples/08_Classes
 main.st is loaded last, after the class files."

| c d f g |
c := Counter new.
c increment; increment; increment.
Transcript showCr: 'c count = ' , c count printString.            "3"
c add: 10.
c add: 2 times: 5.
Transcript showCr: 'c = ' , c printString.                        "Counter(23)"

d := Counter startingAt: 100.
Transcript showCr: 'c + d = ' , (c + d) printString.              "123"

f := Fast new.
f increment; increment.
Transcript showCr: 'f = ' , f printString.                        "Fast Counter(20)"
Transcript showCr: 'f is a Counter: ' , (f isKindOf: Counter) printString.
Transcript showCr: 'Fast superclass = ' , Fast superclass printString.
Transcript showCr: 'created = ' , Counter created printString.    "3"

Transcript showCr: 'hello' shout.                                 "HELLO!"
Transcript showCr: 21 double printString.                         "42"

"A class-side extension (kept in this file: see the note in chapter 8.7)."
NSString class extend [ hello [ ^ 'hello' ] ].
Transcript showCr: NSString hello.                                "hello"

"Redefinition: the existing instance g uses the new method at once."
NSObject subclass: Greeter [
    | name |
    setName: aString [ name := aString ]
    greet [ ^ 'Hello, ' , name ]
].
g := Greeter new.
g setName: 'Alice'.
Transcript showCr: g greet.                                       "Hello, Alice"

NSObject subclass: Greeter [
    | name count |
    setName: aString [ name := aString ]
    greet [
        count := (count ifNil: [0]) + 1.
        ^ 'こんにちは、' , name , ' さん (' , count printString , ' 回目)'
    ]
].
Transcript showCr: g greet.
    "こんにちは、Alice さん (1 回目)"
Transcript showCr: g greet.
    "こんにちは、Alice さん (2 回目)"

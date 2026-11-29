"Chapter 6: blocks and control structures.
 Run with:  .build/debug/stalk Examples/06_Blocks/blocks.st"

"A block is a function object; value / value: calls it"
double := [:x | x * 2].
Transcript showCr: (double value: 21) printString.            "42"
add := [:a :b | a + b].
Transcript showCr: (add value: 3 value: 4) printString.       "7"
hello := ['Hello'].
Transcript showCr: hello value.                               "Hello"
Transcript showCr: [3. 4] value printString.
    "4 (the last expression)"
Transcript showCr: [] value printString.                      "nil"
Transcript showCr: ([:x | | t | t := x * x. t + 1] value: 3) printString.   "10"
Transcript showCr: ([:x :y | x * y] valueWithArguments: #(6 7)) printString. "42"
Transcript showCr: double numArgs printString.                "1"
Transcript showCr: double printString.                        "[:x | x * 2]"
Transcript showCr: ([double value: 1 value: 2] on: Error do: [:e | e messageText]).

"Conditionals are messages to true / false"
n := 5.
Transcript showCr: (n > 3 ifTrue: ['big'] ifFalse: ['small']).            "big"
Transcript showCr: (n > 3 ifTrue: ['big']) printString.                   "'big'"
Transcript showCr: (n > 9 ifTrue: ['big']) printString.                   "nil"
n > 3 ifTrue: [Transcript showCr: 'n is big'].
sign := [:v |
    v > 0 ifTrue: ['plus'] ifFalse: [v < 0 ifTrue: ['minus'] ifFalse: ['zero']]].
Transcript showCr: (sign value: 3) , ' ' , (sign value: -1) , ' ' , (sign value: 0).
    "plus minus zero"
Transcript showCr: ([1 ifTrue: ['x']] on: Error do: [:e | e messageText]).

"nil checks"
name := nil.
Transcript showCr: (name ifNil: ['(no name)']).
    "(no name)"
Transcript showCr: (name ifNil: [0] ifNotNil: [:s | s size]) printString. "0"
name := 'Taro'.
Transcript showCr: (name ifNil: ['(no name)']).                           "Taro"
Transcript showCr: (name ifNil: [0] ifNotNil: [:s | s size]) printString. "4"
Transcript showCr: (name isNil ifTrue: ['nil'] ifFalse: ['not nil']).     "not nil"

"Loops"
3 timesRepeat: [Transcript show: 'ha '].
Transcript cr.                                                "ha ha ha"
0 to: 4 do: [:i | Transcript show: i printString; show: ' '].
Transcript cr.                                                "0 1 2 3 4"
10 to: 1 by: -3 do: [:i | Transcript show: i printString; show: ' '].
Transcript cr.                                                "10 7 4 1"
sum := 0.
1 to: 10 do: [:i | sum := sum + i].
Transcript showCr: sum printString.                           "55"
k := 0.
[k < 3] whileTrue: [k := k + 1].
Transcript showCr: k printString.                             "3"
k := 10.
[k <= 0] whileFalse: [k := k - 3].
Transcript showCr: k printString.                             "-2"
Transcript showCr: ([(k < 3) whileTrue: [k := k + 1]]
    on: MessageNotUnderstood do: [:e | e messageText]).

"and: / or: evaluate the block only when needed"
Transcript showCr: ((3 > 2) and: [2 > 1]) printString.        "true"
Transcript showCr: ((3 > 2) or: [1 / 0]) printString.
    "true (the block is not run)"
Transcript showCr: (false and: [1 / 0]) printString.          "false"
Transcript showCr: (((3 > 2) and: [2 > 1]) and: [1 > 0]) printString.   "true"
Transcript showCr: (3 > 2) not printString.                   "false"
name := nil.
Transcript showCr: (name notNil and: [name size > 0]) printString.      "false"
Transcript showCr: ([name notNil & (name size > 0)]
    on: MessageNotUnderstood do: [:e | e messageText]).

"Closures: a block remembers the variables around it"
makeAdder := [:m | [:x | x + m]].
add10 := makeAdder value: 10.
Transcript showCr: (add10 value: 5) printString.              "15"
makeCounter := [| c | c := 0. [c := c + 1]].
counter := makeCounter value.
counter value. counter value.
Transcript showCr: counter value printString.                 "3"
other := makeCounter value.
Transcript showCr: other value printString.                   "1"
fib := [:i | i < 2 ifTrue: [i] ifFalse: [(fib value: i - 1) + (fib value: i - 2)]].
Transcript showCr: (fib value: 20) printString.               "6765"

"Caution: the variable of an inlined to:do: loop is shared by blocks
 created in the loop"
blocks := NSMutableArray new.
1 to: 3 do: [:i | blocks add: [i * 10]].
Transcript showCr: (blocks collect: [:b | b value]) printString.     "#(30 30 30)"
blocks := NSMutableArray new.
(1 to: 3) do: [:i | blocks add: [i * 10]].
Transcript showCr: (blocks collect: [:b | b value]) printString.     "#(10 20 30)"

"Temporaries must be declared inside methods"
NSObject subclass: Stats [
    total: list [
        | sum |
        sum := 0.
        list do: [:x | sum := sum + x].
        ^ sum
    ]
]
Transcript showCr: (Stats new total: #(1 2 3)) printString.   "6"

"^ inside a block returns from the enclosing method"
NSObject subclass: Finder [
    firstBig: list [
        list do: [:x | x > 10 ifTrue: [^ x]].
        ^ nil
    ]
    makeBlock [ ^ [:x | ^ x] ]
]
NSObject subclass: Judge [
    sign: n [
        n > 0 ifTrue: [^ 'plus'].
        n < 0 ifTrue: [^ 'minus'].
        ^ 'zero'
    ]
]
finder := Finder new.
Transcript showCr: (finder firstBig: #(3 12 5 40)) printString.   "12"
Transcript showCr: (finder firstBig: #(3 5)) printString.         "nil"
Transcript showCr: (Judge new sign: -3).                             "minus"
Transcript showCr:
    ([finder makeBlock value: 3] on: BlockCannotReturn do: [:e | e messageText]).

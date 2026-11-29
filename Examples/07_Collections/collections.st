"Chapter 7: collections.
 Run with:  .build/debug/stalk Examples/07_Collections/collections.st"

"Arrays: literal #( ) and dynamic { }.  Indices start at 0."
fruits := #('apple' 'banana' 'cherry').
Transcript showCr: (fruits at: 0).                            "apple"
Transcript showCr: (fruits at: 2).                            "cherry"
Transcript showCr: fruits first , ' ' , fruits last.          "apple cherry"
Transcript showCr: fruits size printString.                   "3"
Transcript showCr: (fruits at: fruits size - 1).              "cherry"
Transcript showCr: ([fruits at: 3] on: IndexOutOfBounds do: [:e | e messageText]).
Transcript showCr: (fruits at: 3 ifAbsent: ['(none)']).       "(none)"
Transcript showCr: ([#() first] on: Error do: [:e | e messageText]).
n := 2.
Transcript showCr: #(1 n 3) printString.
    "#(1 #n 3): literals are not evaluated"
Transcript showCr: {1. n. 3} printString.                     "#(1 2 3)"
Transcript showCr: {1. 2 + 3. 'a' , 'b'} printString.         "#(1 5 'ab')"
Transcript showCr: #(1 $a 'x' #foo (2 3)) printString.
    "#(1 'a' 'x' #foo #(2 3))"
Transcript showCr: ((#((1 2) (3 4)) at: 1) at: 0) printString. "3"
Transcript showCr: ([#(10 20 30) at: 0 put: 99] on: Error do: [:e | e messageText]).

"Queries and copies"
nums := #(3 1 4 1 5).
Transcript showCr: nums isEmpty printString.                  "false"
Transcript showCr: nums notEmpty printString.                 "true"
Transcript showCr: (nums includes: 4) printString.            "true"
Transcript showCr: (nums indexOf: 4) printString.             "2"
Transcript showCr: (nums indexOf: 99) printString.            "nil"
Transcript showCr: nums reverse printString.                  "#(5 1 4 1 3)"
Transcript showCr: nums sorted printString.                   "#(1 1 3 4 5)"
Transcript showCr: (nums sorted: [:a :b | a > b]) printString. "#(5 4 3 1 1)"
Transcript showCr: (nums , #(9 2)) printString.               "#(3 1 4 1 5 9 2)"
Transcript showCr: (nums copyFrom: 1 to: 3) printString.      "#(1 4 1)"
Transcript showCr: (nums first: 2) printString.               "#(3 1)"
Transcript showCr: nums allButFirst printString.              "#(1 4 1 5)"
Transcript showCr:
    nums max printString , ' ' , nums min printString , ' ' , nums sum printString.
    "5 1 14"
Transcript showCr: nums asSet size printString.               "4"
Transcript showCr: (', ' join: fruits).
    "apple, banana, cherry"
Transcript showCr: (#(1 2) = #(1 2)) printString.             "true"

"Dictionaries"
user := #{'name' -> 'Taro'. 'age' -> 20}.
Transcript showCr: (user at: 'name').                         "Taro"
Transcript showCr: ([user at: 'email'] on: KeyNotFound do: [:e | e messageText]).
Transcript showCr: (user at: 'email' ifAbsent: ['(none)']).   "(none)"
user at: 'email' put: 'taro@example.com'.
Transcript showCr: user size printString.                     "3"
Transcript showCr: (user includesKey: 'age') printString.     "true"
Transcript showCr: user keys sorted printString.
    "#('age' 'email' 'name')"
user removeKey: 'email'.
user keysAndValuesDo: [:k :v | Transcript showCr: k , ' = ' , v printString].
scores := #{#math -> 80. #art -> 95}.
Transcript showCr: (scores at: #math) printString.            "80"
Transcript showCr: (scores collect: [:v | v + 5]) printString.
    "#{#art -> 100. #math -> 85}"
Transcript showCr: (scores select: [:v | v > 90]) printString.   "#{#art -> 95}"
Transcript showCr: (scores inject: 0 into: [:acc :v | acc + v]) printString.   "175"
Transcript showCr: (scores keyAtValue: 95) printString.       "#art"
Transcript showCr: ([scores at: 'math'] on: KeyNotFound do: [:e | e messageText]).
pair := #math -> 80.
Transcript showCr: pair key printString , ' ' , pair value printString.   "#math 80"

"Iteration: do: collect: select: reject: detect: inject:into:"
nums do: [:x | Transcript show: x printString; show: ' '].
Transcript cr.                                                "3 1 4 1 5"
Transcript showCr: (nums collect: [:x | x * 2]) printString.  "#(6 2 8 2 10)"
Transcript showCr: (nums select: [:x | x > 2]) printString.   "#(3 4 5)"
Transcript showCr: (nums reject: [:x | x > 2]) printString.   "#(1 1)"
Transcript showCr: (nums detect: [:x | x > 3]) printString.   "4"
Transcript showCr: (nums detect: [:x | x > 10] ifNone: [nil]) printString.   "nil"
Transcript showCr:
    ([nums detect: [:x | x > 10]] on: Error do: [:e | e messageText]).
Transcript showCr: (nums inject: 0 into: [:acc :x | acc + x]) printString.   "14"
Transcript showCr: (nums anySatisfy: [:x | x > 4]) printString.   "true"
Transcript showCr: (nums allSatisfy: [:x | x > 0]) printString.   "true"
Transcript showCr: (nums count: [:x | x = 1]) printString.    "2"
nums doWithIndex: [:x :i |
    Transcript show: i printString , ':' , x printString , ' '].
Transcript cr.                                                "0:3 1:1 2:4 3:1 4:5"
nums keysAndValuesDo: [:i :x |
    Transcript show: i printString , ':' , x printString , ' '].
Transcript cr.                                                "0:3 1:1 2:4 3:1 4:5"
nums do: [:x | Transcript show: x printString] separatedBy: [Transcript show: ', '].
Transcript cr.                                                "3, 1, 4, 1, 5"
Transcript showCr:
    (#(1 2 3) with: #(10 20 30) collect: [:x :y | x + y]) printString.
    "#(11 22 33)"
Transcript showCr:
    (((#(1 2 3 4 5 6) select: [:x | x even]) collect: [:x | x * x])
        inject: 0 into: [:acc :x | acc + x]) printString.
    "56"
Transcript showCr: ('hello' collect: [:ch | ch asUppercase]).   "HELLO"
Transcript showCr: ('hello' select: [:ch | ch ~= 'l']).         "heo"

"Mutable collections"
list := NSMutableArray new.
list add: 'a'; add: 'b'; add: 'c'.
Transcript showCr: list printString.                          "#('a' 'b' 'c')"
list at: 1 put: 'B'.
list addFirst: 'z'.
list addAll: #('d' 'e').
Transcript showCr: list printString.
    "#('z' 'a' 'B' 'c' 'd' 'e')"
Transcript showCr: list removeFirst , list removeLast.        "ze"
list remove: 'B'.
Transcript showCr: list printString.                          "#('a' 'c' 'd')"
list removeAll.
Transcript showCr: list isEmpty printString.                  "true"
Transcript showCr: ([list removeFirst] on: Error do: [:e | e messageText]).
copy := #(3 1 2) mutableCopy.
copy add: 0; sort.
Transcript showCr: copy printString.                          "#(0 1 2 3)"
Transcript showCr:
    ([#(3 1 2) add: 0] on: MessageNotUnderstood do: [:e | e messageText]).
dyn := {10. 20}.
dyn add: 30.
Transcript showCr: dyn printString.
    "#(10 20 30): { } arrays are mutable"
table := NSMutableDictionary new.
table at: 'one' put: 1; at: 'two' put: 2.
Transcript showCr: table printString.
    "#{'one' -> 1. 'two' -> 2}"
Transcript showCr: (table at: 'three' ifAbsentPut: [3]) printString.   "3"
Transcript showCr:
    ([NSDictionary new at: 1 put: 2] on: Error do: [:e | e messageText]).
set := NSMutableSet new.
set add: 1; add: 1; add: 2.
Transcript showCr: set size printString.                      "2"

"Ranges"
Transcript showCr: (1 to: 5) printString.                     "#(1 2 3 4 5)"
Transcript showCr: ((1 to: 5) collect: [:i | i * i]) printString.   "#(1 4 9 16 25)"
Transcript showCr: ((1 to: 10) select: [:i | i even]) printString.  "#(2 4 6 8 10)"
Transcript showCr: ((1 to: 10) inject: 0 into: [:acc :i | acc + i]) printString.
    "55"
Transcript showCr: (1 to: 0) printString.                     "#()"

"Smalltalk names and Cocoa names"
Transcript showCr: nums size printString , ' ' , nums count printString.
    "5 5"
Transcript showCr:
    (nums at: 1) printString , ' ' , (nums objectAtIndex: 1) printString. "1 1"
Transcript showCr: (user at: 'name') , ' ' , (user objectForKey: 'name').
    "Taro Taro"
Transcript showCr: (user objectForKey: 'missing') printString.
    "nil"
Transcript showCr:
    ([nums objectAtIndex: 9] on: ObjCException do: [:e | e class name]).
    "ObjCException"
Transcript showCr: #() firstObject printString.               "nil"

"nil inside collections"
withNil := {1. nil. 3}.
Transcript showCr: withNil printString.                       "#(1 nil 3)"
Transcript showCr: withNil size printString.                  "3"
Transcript showCr: (withNil at: 1) printString.               "nil"
Transcript showCr: (withNil objectAtIndex: 1) printString.    "NSNull null"
Transcript showCr: (withNil select: [:x | x notNil]) printString.        "#(1 3)"
Transcript showCr: (withNil collect: [:x | x ifNil: [0]]) printString.   "#(1 0 3)"
Transcript showCr: ([withNil collect: [:x | x + 1]]
    on: MessageNotUnderstood do: [:e | e messageText]).
table at: 'empty' put: nil.
Transcript showCr: (table at: 'empty') printString.           "nil"
Transcript showCr: (table includesKey: 'empty') printString.  "true"
Transcript showCr:
    ([list addObject: nil] on: ObjCException do: [:e | 'ObjCException']).

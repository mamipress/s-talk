"Chapter 4: message expressions.
 Run with:  .build/debug/stalk Examples/04_Messages/messages.st
 Each line prints the expression's value to the Transcript (standard output)."

"Unary, binary, keyword messages"
Transcript showCr: 3 factorial printString.                   "6"
Transcript showCr: 'hello' size printString.                  "5"
Transcript showCr: 'hello' reversed.                          "olleh"
Transcript showCr: (3 + 4) printString.                       "7"
Transcript showCr: 'Hello' , ', world'.                       "Hello, world"
Transcript showCr: (3 max: 9) printString.                    "9"
Transcript showCr: (5 between: 1 and: 10) printString.        "true"
Transcript showCr: ('hello' copyFrom: 1 to: 3).               "ell"

"Precedence: unary > binary > keyword; binary goes left to right"
Transcript showCr: (3 + 4 * 2) printString.                   "14"
Transcript showCr: (3 + (4 * 2)) printString.                 "11"
Transcript showCr: (2 + 3 factorial) printString.             "8"
Transcript showCr: ((2 + 3) factorial) printString.           "120"
Transcript showCr: (2 raisedTo: 3 + 1) printString.           "16"
Transcript showCr: (10 max: 3 factorial) printString.         "10"
Transcript showCr: ((3 max: 9) min: 5) printString.           "5"
Transcript showCr: 3 factorial printString.                   "6"

"Two keyword messages in a row need parentheses"
Transcript showCr:
    ([3 max: 9 min: 5] on: MessageNotUnderstood do: [:e | e messageText]).

"Statements, assignment, comments"
x := 3 + 4.
y := x * 2.
Transcript showCr: y printString.                             "14"
a := b := 5.
Transcript showCr: (a + b) printString.                       "10"
Transcript showCr: ("a comment" 1 "another" + 2) printString. "3"
Transcript showCr: 'it''s'.                                   "it's"

"Comparison"
Transcript showCr: (3 = 3) printString.                       "true"
Transcript showCr: (3 ~= 4) printString.                      "true"
Transcript showCr: ('abc' = 'abc') printString.               "true"
Transcript showCr: (#(1 2) = #(1 2)) printString.             "true"
Transcript showCr: (#(1 2) == #(1 2)) printString.            "false"

"Cascade: several messages to the same receiver"
Transcript show: 'a'; show: 'b'; cr.                          "ab"
list := NSMutableArray new.
list add: 1; add: 2; add: 3.
Transcript showCr: list printString.                          "#(1 2 3)"
Transcript showCr: (NSMutableArray new add: 1; add: 2; yourself) printString.
    "#(1 2)"
Transcript showCr: (NSMutableArray new add: 1; add: 2) printString.             "2"
Transcript showCr: (3 + 4; * 10) printString.                 "30"

"Errors are ordinary objects; catch them to keep going"
Transcript showCr: ([3 foo] on: MessageNotUnderstood do: [:e | e messageText]).
Transcript showCr: ([3 + 4 printString] on: Error do: [:e | e messageText]).

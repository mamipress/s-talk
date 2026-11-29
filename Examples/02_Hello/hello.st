"Chapter 2: Hello World in the workspace.
 Run with:  stalk Examples/02_Hello/hello.st
 In the workspace, put the cursor on a line and use Do it (Cmd-D)
 or Print it (Cmd-P)."

"2.2 Do it: write to the Transcript"
Transcript showCr: 'Hello, world'.

"2.3 Print it: look at the value of an expression"
3 + 4.                        "7"
'Hello' , ', world'.          "'Hello, world'"
'Hello, world' size.          "12"
'Hello' reversed.             "'olleH'"
'hello' uppercaseString.      "'HELLO'"
3 + 4 * 2.                    "14 (binary messages go left to right)"

"2.4 Inspect it: objects worth looking into"
{1. 'two'. 3 @ 4}.
NSDate date.

"2.5 Variables need no declaration"
name := 'world'.
'Hello, ' , name.             "'Hello, world'"
name size.                    "5"
name := 'Smalltalk'.
Transcript showCr: 'Hello, ' , name.

"2.7 Errors (uncomment a line to see the message)"
"'Hello' sise."
    "MessageNotUnderstood: 'Hello' does not understand #sise (did you mean #size?)"
"nil size."
    "MessageNotUnderstood: nil does not understand #size
         (sending messages to nil is an error)"
"greeting size."              "Error: undefined variable 'greeting'"
"'Hello' , 3."                "TypeMismatch: #, expects a String but got 3"
"3 + ."
    "SyntaxError: line 1, column 5: expected expression, found '.'"

Transcript showCr: 'done'.

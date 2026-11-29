# s-talk tests

`swift run stalk-test` runs everything and exits non-zero if anything fails:

1. **unit checks** — lexer, parser and compiler (resolution/inlining) checks written in Swift
   (`Sources/stalk-test/main.swift`, using `STDebug.tokens/parse/compile`).
2. **golden tests** — every `Tests/golden/*.st` file, run in a fresh interpreter.
3. **runner checks** — acceptance criteria that need measurement: fast path vs. general path
   comparison and timing (criterion 11) and the 1,000,000-allocation memory check (criterion 12).

`swift run stalk-test <filter>` runs only checks whose name contains `<filter>`
(e.g. `stalk-test 06-objc`, `stalk-test unit`, `stalk-test runner`).

## Golden file format

A golden file is an ordinary s-talk source file. Each top-level statement (ended by `.`) is
evaluated in order, in its own doIt, sharing workspace variables. Expectations are comments that
start with `=>` placed after the statement (before the next statement):

| comment                 | meaning                                                                  |
|-------------------------|--------------------------------------------------------------------------|
| `"=> 42"`               | the statement's value has exactly this `printString`                     |
| `"=>~ text"`            | the `printString` contains `text` (for values that vary, e.g. dates)    |
| `"=> error: text"`      | the statement raises an error whose `Class: messageText` contains `text` |
| `"=> out: text"`        | Transcript output of the statement equals `text` (`\n`, `\t` escapes)    |
| `"=> handled: text"`    | an error containing `text` was reported to the callback error handler    |

Several expectations may follow one statement. A statement without expectations must run
without error. Comments not starting with `=>` are ordinary comments. Expectations cannot contain
a double quote (it would end the comment).

Note: because each statement is its own doIt, a block containing `^` must be evaluated in the same
statement that created it; otherwise `^` raises BlockCannotReturn (its home context has returned).

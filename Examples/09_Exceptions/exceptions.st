"Chapter 9: errors and exceptions.
 Run with:  stalk Examples/09_Exceptions/exceptions.st
 Every error below is caught, so the file runs to the end."

| log count r account scores |

"9.1 an error inside a method"
NSObject subclass: Scores [
    | total count |
    init [ super init. total := 0. count := 0. ^ self ]
    add: n [ total := total + n. count := count + 1 ]
    average [ ^ total / count ]
].

"9.2 on:do: (try / catch)"
scores := Scores new.
r := [scores average] on: ZeroDivide do: [:e | 0].
Transcript showCr: 'average of nothing -> ' , r printString.                    "0"
scores add: 80; add: 90.
r := [scores average] on: ZeroDivide do: [:e | 0].
Transcript showCr: 'average -> ' , r printString.                               "85"
r := [1 / 0] on: ZeroDivide do: [:e | 0].
Transcript showCr: '1 / 0 handled -> ' , r printString.                         "0"
r := [1 / 0] on: ZeroDivide do: [:e | e messageText].
Transcript showCr: 'messageText -> ' , r.
    "division by zero"
r := [10 / 2] on: ZeroDivide do: [:e | 0].
Transcript showCr: 'no error -> ' , r printString.                              "5"
r := ['abc' lenght] on: MessageNotUnderstood do: [:e | e messageText].
Transcript showCr: r.
r := [nil foo] on: ZeroDivide, MessageNotUnderstood do: [:e | e class name].
Transcript showCr: 'exception set -> ' , r.
    "MessageNotUnderstood"

"9.3 ensure: and ifCurtailed: (finally)"
log := NSMutableArray new.
r := [[log add: 'work'. 1 / 0] ensure: [log add: 'cleanup']]
        on: ZeroDivide do: [:e | log add: 'handler'. -1].
Transcript showCr: 'ensure: ' , log printString , ' -> ' , r printString.
    "#('work' 'cleanup' 'handler') -> -1"
log := NSMutableArray new.
[log add: 'work'. 42] ensure: [log add: 'cleanup'].
Transcript showCr: 'ensure without error: ' , log printString.
    "#('work' 'cleanup')"
log := NSMutableArray new.
[[log add: 'work'. 42] ifCurtailed: [log add: 'curtailed']]
    on: Error do: [:e | 0].
[[log add: 'work'. nil foo] ifCurtailed: [log add: 'curtailed']]
    on: Error do: [:e | 0].
Transcript showCr: 'ifCurtailed: ' , log printString.
    "#('work' 'work' 'curtailed')"

"9.4 signal: and an exception class of our own"
r := [Error signal: 'something went wrong'] on: Error do: [:e | e messageText].
Transcript showCr: 'signal: -> ' , r.

Error subclass: InsufficientFunds [
    | needed |
    needed [ ^ needed ]
    needed: n [ needed := n ]
].

NSObject subclass: Account [
    | balance |
    init [ super init. balance := 0. ^ self ]
    balance [ ^ balance ]
    deposit: n [
        n <= 0 ifTrue: [^ Error signal: 'deposit must be positive'].
        balance := balance + n
    ]
    withdraw: n [
        n > balance ifTrue: [
            ^ (InsufficientFunds new needed: n - balance)
                signal: 'not enough money'].
        balance := balance - n
    ]
].

account := Account new.
account deposit: 1000.
r := [account withdraw: 1300. 'ok']
        on: InsufficientFunds
        do: [:e | e messageText , ' (short by ' , e needed printString , ')'].
Transcript showCr: r.
    "not enough money (short by 300)"
r := [account deposit: -5. 'ok'] on: Error do: [:e | e messageText].
Transcript showCr: r.
    "deposit must be positive"
Transcript showCr: 'balance = ' , account balance printString.
    "1000"

"9.5 kinds of exceptions"
{ [1 / 0].
  [nil foo].
  [3 + 'x'].
  [#(10 20 30) at: 3].
  [#{#a -> 1} at: #b].
  [#(1 2 3) objectAtIndex: 10].
  [NSString stringWithContentsOfFile: '/no/such/file.txt'
      encoding: NSUTF8StringEncoding error: nil].
  [sys evaluate: '3 +'].
  [zork + 1] } do: [:block |
    Transcript showCr:
        (block on: Error do: [:e | e class name , ': ' , e messageText])].

"9.6 retry, return:, pass"
count := 0.
r := [count := count + 1. count < 3 ifTrue: [Error signal: 'not yet']. count]
        on: Error do: [:e | e retry].
Transcript showCr: 'retry -> ' , r printString.                                 "3"
r := [1 / 0. 'not reached'] on: ZeroDivide do: [:e | e return: 99].
Transcript showCr: 'return: -> ' , r printString.                               "99"
r := [[1 / 0] on: ZeroDivide do: [:e | e pass]]
        on: Error do: [:e | 'outer got ' , e messageText].
Transcript showCr: 'pass -> ' , r.
    "outer got division by zero"
r := [[1 / 0] on: ZeroDivide do: [:e | Error signal: 'wrapped: ' , e messageText]]
        on: Error do: [:e | e messageText].
Transcript showCr: r.
    "wrapped: division by zero"

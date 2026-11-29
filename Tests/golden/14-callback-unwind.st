"DESIGN 3.5 (v0.2): errors and non-local returns inside callbacks that ObjC makes synchronously during
 one of s-talk's own foreign calls are recorded as a pending unwind and re-thrown when that call returns.
 Callbacks with no enclosing foreign call (timers, run loop) still go to the error handler."
| log n caught f r op count |

"^ out of enumerateObjectsUsingBlock: returns from the enclosing block's home"
"(each top-level statement is its own doIt, so a block with ^ is created and used in the same statement)"
[:arr | arr enumerateObjectsUsingBlock: [:o :i :s | o = 2 ifTrue: [^ 'found ', i printString]]. 'not found'] value: #(1 2 3). "=> 'found 1'"
[:arr | arr enumerateObjectsUsingBlock: [:o :i :s | o = 2 ifTrue: [^ 'found ', i printString]]. 'not found'] value: #(5 6). "=> 'not found'"

"the remaining callbacks do not run after the ^"
log := NSMutableArray new.
[#(1 2 3 4) enumerateObjectsUsingBlock: [:o :i :s | log add: o. o = 2 ifTrue: [^ o]]] value. "=> 2"
log. "=> #(1 2)"

"^ from a doIt-level block"
[#(10 20 30) enumerateObjectsUsingBlock: [:o :i :s | i = 1 ifTrue: [^ o * 2]]. 99] value. "=> 40"

"on:do: around an enumeration catches the error exactly once; the block body ran exactly once"
n := 0. caught := 0.
r := [#(1 2 3) enumerateObjectsUsingBlock: [:o :i :s | n := n + 1. Error signal: 'boom ', o printString]. 'completed']
    on: Error do: [:e | caught := caught + 1. e messageText].
r. "=> 'boom 1'"
n. "=> 1"
caught. "=> 1"

"the error keeps its class and can be retried or returned"
[#(1) enumerateObjectsUsingBlock: [:o :i :s | nil foo]] on: MessageNotUnderstood do: [:e | e class]. "=> MessageNotUnderstood"
[#(1) enumerateObjectsUsingBlock: [:o :i :s | 1 / 0]] on: ZeroDivide do: [:e | e return: 7]. "=> 7"
count := 0.
[#(1 2) enumerateObjectsUsingBlock: [:o :i :s | count := count + 1. count < 3 ifTrue: [Error signal: 'again']]. count]
    on: Error do: [:e | e retry]. "=> 4"

"ObjC exceptions inside the callback travel the same way"
[#(1) enumerateObjectsUsingBlock: [:o :i :s | #() objectAtIndex: 3]] on: ObjCException do: [:e | 'objc']. "=> 'objc'"

"a comparator that raises inside sortedArrayUsingComparator:"
n := 0.
[#(3 1 2) sortedArrayUsingComparator: [:x :y | n := n + 1. Error signal: 'bad compare']] on: Error do: [:e | e messageText]. "=> 'bad compare'"
n. "=> 1"
#(3 1 2) sortedArrayUsingComparator: [:x :y | x foo: y]. "=> error: does not understand #foo:"
[#(3 1 2) sortedArrayUsingComparator: [:x :y | ^ 'early']] value. "=> 'early'"

"nested enumerate inside enumerate"
log := NSMutableArray new.
r := [#(1 2) enumerateObjectsUsingBlock: [:a :i :s |
        #(10 20) enumerateObjectsUsingBlock: [:b :j :t | log add: a + b. (a = 1 and: [b = 20]) ifTrue: [Error signal: 'inner']]].
      'done'] on: Error do: [:e | e messageText].
r. "=> 'inner'"
log. "=> #(11 21)"
[#(1 2) enumerateObjectsUsingBlock: [:a :i :s | #(10 20) enumerateObjectsUsingBlock: [:b :j :t | b = 20 ifTrue: [^ a + b]]]. 0] value. "=> 21"

"ensure: blocks run, inside and outside the callback (unwinding happens before the handler runs: DESIGN 2.3)"
log := NSMutableArray new.
r := [[#(1 2) enumerateObjectsUsingBlock: [:o :i :s | [Error signal: 'x'] ensure: [log add: 'inner ensure']]]
        ensure: [log add: 'outer ensure']] on: Error do: [:e | log add: 'handler'. e messageText].
r. "=> 'x'"
log. "=> #('inner ensure' 'outer ensure' 'handler')"
log := NSMutableArray new.
[[#(1 2) enumerateObjectsUsingBlock: [:o :i :s | ^ o]] ensure: [log add: 'ensured']] value. "=> 1"
log. "=> #('ensured')"
log := NSMutableArray new.
[[#(1) enumerateObjectsUsingBlock: [:o :i :s | Error signal: 'c']] ifCurtailed: [log add: 'curtailed']] on: Error do: [:e | nil].
log. "=> #('curtailed')"

"fast send path: NSBlockOperation start (v@:) runs the block synchronously"
op := NSBlockOperation blockOperationWithBlock: [Error signal: 'from operation'].
[op start. 'no error'] on: Error do: [:e | e messageText]. "=> 'from operation'"
[(NSBlockOperation blockOperationWithBlock: [^ 'returned from op']) start. 'fell through'] value. "=> 'returned from op'"

"calling an ObjC block object from Smalltalk is a foreign call too"
op := NSBlockOperation blockOperationWithBlock: [Error signal: 'via block object'].
[op executionBlocks first value] on: Error do: [:e | e messageText]. "=> 'via block object'"

"a ^ whose home has returned is still a BlockCannotReturn error, now raised by the foreign call"
f := [:x | [:o :i :s | ^ o]] value: 0.
#(1) enumerateObjectsUsingBlock: f. "=> error: BlockCannotReturn"

"the interpreter is usable afterwards (no stale pending state)"
r := NSMutableArray new.
#(1 2 3) enumerateObjectsUsingBlock: [:o :i :s | r add: o].
r. "=> #(1 2 3)"

"callbacks with no enclosing s-talk foreign call still go to the error handler"
NSTimer scheduledTimerWithTimeInterval: 0.01 repeats: false block: [:t | nil fromTimer].
sys runLoopFor: 0.2. "=> handled: nil does not understand #fromTimer"

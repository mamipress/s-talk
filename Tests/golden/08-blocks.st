"Criterion 8: APIs that take ObjC blocks."
| r sum seen b |

"enumerateObjectsUsingBlock: (signature v@?@Q^B from the built-in table)"
r := NSMutableArray new.
#(10 20 30) enumerateObjectsUsingBlock: [:obj :idx :stop | r add: obj + idx].
r. "=> #(10 21 32)"

"Stopping through the BOOL * argument"
r := NSMutableArray new.
#(1 2 3 4) enumerateObjectsUsingBlock: [:obj :idx :stop | r add: obj. idx = 1 ifTrue: [stop value: true]].
r. "=> #(1 2)"

"Blocks may take fewer arguments than the callback provides"
sum := 0.
#(1 2 3) enumerateObjectsUsingBlock: [:obj | sum := sum + obj].
sum. "=> 6"

"sortedArrayUsingComparator: (q@?@@)"
#(3 1 2) sortedArrayUsingComparator: [:x :y | x compare: y]. "=> #(1 2 3)"
#(3 1 2) sortedArrayUsingComparator: [:x :y | y compare: x]. "=> #(3 2 1)"
#('pear' 'fig' 'banana') sortedArrayUsingComparator: [:x :y | x size < y size ifTrue: [-1] ifFalse: [x size > y size ifTrue: [1] ifFalse: [0]]]. "=> #('fig' 'pear' 'banana')"

"BOOL-returning test blocks"
#(5 8 13 21) indexOfObjectPassingTest: [:obj :idx :stop | obj > 10]. "=> 2"
(#(1 2 3 4) indexesOfObjectsPassingTest: [:obj :idx :stop | obj even]) count. "=> 2"

"Dictionaries and sets"
seen := NSMutableArray new.
#{#a -> 1. #b -> 2} enumerateKeysAndObjectsUsingBlock: [:k :v :stop | seen add: v].
(seen sorted). "=> #(1 2)"
sum := 0.
(NSSet setWithArray: #(1 2 3)) enumerateObjectsUsingBlock: [:o :stop | sum := sum + o].
sum. "=> 6"

"Lines of a string"
r := NSMutableArray new.
'one
two' enumerateLinesUsingBlock: [:line :stop | r add: line].
r. "=> #('one' 'two')"

"NSPredicate with a block"
(#(1 2 3 4 5) filteredArrayUsingPredicate: (NSPredicate predicateWithBlock: [:o :bindings | o > 3])). "=> #(4 5)"

"Explicit signature with asBlock:"
b := [:x :y | x - y] asBlock: 'q@?@@'.
b signature. "=> 'q@?@@'"
#(1 3 2) sortedArrayUsingComparator: b. "=> #(1 2 3)"
[:x | x] asBlock: 'q@?@@@'. "=>~ [:x | x]"
[:x :y :z | x] asBlock: 'v@?@'. "=> error: block takes 3 arguments but signature 'v@?@' provides 1"
[:x | x] asBlock: 'not a signature'. "=> error: TypeMismatch"

"Errors inside synchronous callbacks propagate out of the foreign call (DESIGN 3.5 v0.2; more in 14-callback-unwind.st)"
#(1 2) enumerateObjectsUsingBlock: [:o :i :s | o foo]. "=> error: does not understand #foo"
#(3 1 2) sortedArrayUsingComparator: [:x :y | 'not a number']. "=> error: TypeMismatch"
#(1) enumerateObjectsUsingBlock: [:a :b :c :d | a]. "=> error: takes 4 arguments"

"^ crosses a synchronous callback boundary"
[:x | #(1) enumerateObjectsUsingBlock: [:o :i :s | ^ o]. 'after'] value: 0. "=> 1"

"A block survives being copied and stored by Foundation (NSBlockOperation keeps it)"
r := NSMutableArray new.
b := NSBlockOperation blockOperationWithBlock: [r add: 'ran'].
b start.
r. "=> #('ran')"
b := nil.

"Calling an ObjC block object from Smalltalk"
b := (NSBlockOperation blockOperationWithBlock: [r add: 'again']) executionBlocks first.
b value.
r. "=> #('ran' 'again')"

"Callbacks from a background thread: void blocks are delivered asynchronously on the main thread"
r := NSMutableArray new.
(NSOperationQueue new) addOperationWithBlock: [r add: 'from queue'].
sys runLoopFor: 0.5.
r. "=> #('from queue')"

"Concurrent sorting (NSSortConcurrent = 1) with a non-void block: callbacks arrive on worker threads
 while the main thread is blocked in the call. They cannot run, and the call raises instead of
 deadlocking or silently returning a wrong result."
r := (1 to: 20000) collect: [:i | 20000 - i].
(r sortedArrayWithOptions: 1 usingComparator: [:x :y | x compare: y]) first. "=> error: concurrent options are not supported for non-void blocks"
"Without the concurrent option it works"
(r sortedArrayWithOptions: 0 usingComparator: [:x :y | x compare: y]) first. "=> 0"

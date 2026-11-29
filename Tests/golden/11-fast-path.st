"Criterion 11 (golden part): the typed fast path and the general libffi path give the same results.
 The timing part (100k sends < 1 s) and an exhaustive comparison are runner checks in stalk-test."
| exprs fast general before |

exprs := [{'abc' uppercaseString. #(1 2 3) count. '2.5' doubleValue. 'xy' hasPrefix: 'x'. '-7' integerValue.
          #(4 5 6) objectAtIndex: 2. 'a' stringByAppendingString: 'b'. NSObject new isKindOfClass: NSObject.
          (NSMutableArray new) addObject: 1; yourself. 'q' copy. 'w' mutableCopy. (NSString alloc) initWithString: 'i'}].
sys fastPath. "=> true"
before := sys fastPathCalls.
fast := exprs value.
sys fastPathCalls > before. "=> true"
sys fastPath: false.
before := sys fastPathCalls.
general := exprs value.
sys fastPathCalls = before. "=> true"
sys fastPath: true.
fast = general. "=> true"
fast. "=> #('ABC' 3 2.5 true -7 6 'ab' true #(1) 'q' 'w' 'i')"
sys fastPath: false.
[#(1) objectAtIndex: 4] on: Error do: [:e | e exception name]. "=> 'NSRangeException'"
sys fastPath: true.
[#(1) objectAtIndex: 4] on: Error do: [:e | e exception name]. "=> 'NSRangeException'"
(sys millisecondsToRun: [1 to: 100000 do: [:i | #(1 2 3) count]]) < 1000. "=> true"

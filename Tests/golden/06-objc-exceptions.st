"Criterion 6: ObjC exceptions are caught with on:do: and never crash the process."
| r e |

[#(1 2 3) objectAtIndex: 10] on: Error do: [:ex | 'caught']. "=> 'caught'"
[#(1 2 3) objectAtIndex: 10] on: ObjCException do: [:ex | ex class]. "=> ObjCException"
[#(1 2 3) objectAtIndex: 10] on: Error do: [:ex | ex messageText]. "=>~ NSRangeException"
[#(1 2 3) objectAtIndex: 10] on: Error do: [:ex | ex exception name]. "=> 'NSRangeException'"
[#(1 2 3) objectAtIndex: 10] on: Error do: [:ex | ex exception class]. "=>~ NSException"
#(1 2 3) objectAtIndex: 10. "=> error: ObjCException: NSRangeException"

"General (libffi) path and fast path both catch"
[(NSMutableArray new) insertObject: 1 atIndex: 5] on: Error do: [:ex | ex exception name]. "=> 'NSRangeException'"
[(NSMutableDictionary new) setObject: nil forKey: 'k'] on: Error do: [:ex | ex exception name]. "=> 'NSInvalidArgumentException'"
[NSString stringWithString: nil] on: Error do: [:ex | 'nil arg caught']. "=> 'nil arg caught'"
['abc' substringFromIndex: 10] on: Error do: [:ex | ex exception name]. "=> 'NSRangeException'"

"Invalid arguments detected by Foundation"
[(NSArray new) mutableCopy addObject: nil] on: Error do: [:ex | ex exception name]. "=> 'NSInvalidArgumentException'"

"Explicitly raised exceptions (variadic raise:format:)"
[NSException raise: 'MyError' format: 'code %d' with: 7] on: Error do: [:ex | ex messageText]. "=> 'MyError: code 7'"
[(NSException exceptionWithName: 'Custom' reason: 'why' userInfo: nil) raise] on: Error do: [:ex | ex exception reason]. "=> 'why'"

"ensure: runs when an ObjC exception unwinds"
r := NSMutableArray new.
[[#() objectAtIndex: 0] ensure: [r add: 'ensured']] on: Error do: [:ex | r add: 'handled'].
r. "=> #('ensured' 'handled')"

"retry after an ObjC exception"
r := 0.
[r := r + 1. #(1 2) objectAtIndex: 3 - r] on: Error do: [:ex | ex retry]. "=> 2"

"The process survives many exceptions"
r := 0.
1 to: 1000 do: [:i | [#() objectAtIndex: i] on: Error do: [:ex | r := r + 1]].
r. "=> 1000"

"Exceptions inside a block callback do not unwind through Foundation: they are caught at the callback
 boundary and re-raised when enumerateObjectsUsingBlock: returns (DESIGN 3.5 v0.2)"
#(1 2) enumerateObjectsUsingBlock: [:o :i :stop | #() objectAtIndex: 5]. "=> error: NSRangeException"

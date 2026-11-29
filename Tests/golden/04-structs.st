"Criterion 4: structs (NSRect / NSPoint / NSSize / NSRange) as arguments and return values."
| v r s p rect |

"Return values"
'hello world' rangeOfString: 'world'. "=> (location: 6 length: 5)"
('hello world' rangeOfString: 'world') location. "=> 6"
('hello world' rangeOfString: 'world') length. "=> 5"
('hello' rangeOfString: 'zzz') location > 1000000. "=> true"

"Arguments"
'hello world' substringWithRange: ('hello world' rangeOfString: 'world'). "=> 'world'"
'hello world' substringWithRange: {0. 5}. "=> 'hello'"
'abc' substringWithRange: 3. "=> error: TypeMismatch: argument 1 of #substringWithRange: expects struct _NSRange but got 3"

"Points, sizes, rects through NSValue"
v := NSValue valueWithPoint: 3 @ 4.
v pointValue. "=> 3@4"
(NSValue valueWithPoint: 3 @ 4) pointValue x. "=> 3"
(NSValue valueWithSize: (NSValue valueWithSize: {10. 20}) sizeValue) sizeValue. "=> (width: 10 height: 20)"
r := NSValue valueWithRect: (0 @ 0 extent: 100 @ 50).
r rectValue. "=> (0@0 extent: 100@50)"
r rectValue origin. "=> 0@0"
r rectValue size. "=> (width: 100 height: 50)"
r rectValue width. "=> 100"
r rectValue corner. "=> 100@50"
(NSValue valueWithRange: {2. 3}) rangeValue. "=> (location: 2 length: 3)"
(NSValue valueWithRect: {1. 2. 3. 4}) rectValue. "=> (1@2 extent: 3@4)"

"Nested structs: NSRect = {CGPoint, CGSize}"
rect := 10 @ 20 extent: 30 @ 40.
rect x. "=> 10"
rect height. "=> 40"
(rect containsPoint: 15 @ 25). "=> true"
(NSValue valueWithRect: rect) rectValue = rect. "=> true"

"Point arithmetic"
(1 @ 2) + (3 @ 4). "=> 4@6"
(1 @ 2) * 3. "=> 3@6"
(3 @ 4) - 1. "=> 2@3"

"Struct passed where a different but layout-compatible struct is expected (NSPoint for NSSize)"
(NSValue valueWithSize: 5 @ 6) sizeValue. "=> (width: 5 height: 6)"

"Mismatched struct layouts are errors"
NSValue valueWithRect: 3 @ 4. "=> error: TypeMismatch: argument 1 of #valueWithRect: expects struct CGRect but got 3@4"
NSValue valueWithRange: {1. 2. 3}. "=> error: expects struct _NSRange"

"Struct-returning methods on arbitrary objects"
(NSValue valueWithRect: (1 @ 1 extent: 2 @ 2)) rectValue class. "=>~ NSConcreteValue"

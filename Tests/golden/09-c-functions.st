"Criterion 9: C functions (built-in type table, header-inline wrappers, sys cFunction:types:)."
| makeRect fromRect rect strlen |

makeRect := sys cFunction: 'NSMakeRect'.
makeRect. "=> a CFunction(NSMakeRect '{CGRect={CGPoint=dd}{CGSize=dd}}dddd')"
rect := makeRect value: 1 value: 2 value: 30 value: 40.
rect. "=> (1@2 extent: 30@40)"
fromRect := sys cFunction: 'NSStringFromRect'.
fromRect value: rect. "=> '{{1, 2}, {30, 40}}'"
(sys cFunction: 'NSMakePoint') value: 5 value: 6. "=> 5@6"
(sys cFunction: 'NSMakeSize') value: 7 value: 8. "=> (width: 7 height: 8)"
(sys cFunction: 'NSMakeRange') value: 3 value: 4. "=> (location: 3 length: 4)"
(sys cFunction: 'NSStringFromRange') value: {3. 4}. "=> '{3, 4}'"
(sys cFunction: 'NSStringFromPoint') value: 1.5 @ 2. "=> '{1.5, 2}'"
(sys cFunction: 'NSRectFromString') value: '{{1, 2}, {3, 4}}'. "=> (1@2 extent: 3@4)"
(sys cFunction: 'NSWidth') value: rect. "=> 30.0"
(sys cFunction: 'NSMaxX') value: rect. "=> 31.0"
(sys cFunction: 'NSIntersectionRect') value: (0@0 extent: 10@10) value: (5@5 extent: 10@10). "=> (5@5 extent: 5@5)"
(sys cFunction: 'NSPointInRect') value: 3@3 value: rect. "=> true"
(sys cFunction: 'NSEqualRects') value: rect value: rect. "=> true"
(sys cFunction: 'NSStringFromClass') value: NSArray. "=> 'NSArray'"
(sys cFunction: 'NSClassFromString') value: 'NSDictionary'. "=> NSDictionary"
(sys cFunction: 'NSSelectorFromString') value: 'at:put:'. "=> #at:put:"
(sys cFunction: 'NSStringFromSelector') value: #count. "=> 'count'"
(sys cFunction: 'NSHomeDirectory') value size > 0. "=> true"
(sys cFunction: 'CGRectGetMidX') value: (0@0 extent: 10@10). "=> 5.0"

"libc"
(sys cFunction: 'strlen') value: 'hello'. "=> 5"
(sys cFunction: 'abs') value: -42. "=> 42"
(sys cFunction: 'pow') value: 2 value: 10. "=> 1024.0"
(sys cFunction: 'getpid') value > 0. "=> true"

"Declaring a function's types explicitly"
strlen := sys cFunction: 'strlen' types: 'Q*'.
strlen value: 'abcdef'. "=> 6"
(sys cFunction: 'labs' types: 'qq') value: -7. "=> 7"
(sys cFunction: 'atan2' types: 'ddd') value: 1 value: 1. "=> 0.7853981633974483"
(sys cFunction: 'getenv' types: '**') value: 'NO_SUCH_VARIABLE_XYZ'. "=> nil"
sys import: 'AppKit'. "=> true"
(sys cFunction: 'NSBeep' types: 'v') name. "=> 'NSBeep'"
sys import: 'NoSuchFrameworkXyz'. "=> error: could not load 'NoSuchFrameworkXyz'"

"Errors"
sys cFunction: 'noSuchFunctionXyz' types: 'v'. "=> error: C function 'noSuchFunctionXyz' not found"
sys cFunction: 'getuid'. "=> error: no type information for C function 'getuid'" "(unistd.h is not in the API metadata)"
(sys cFunction: 'atan2') value: 0 value: 1. "=> 0.0" "(declared above with types:)"
(sys cFunction: 'strlen') value: 42. "=> error: TypeMismatch: argument 1 of strlen expects C string (*) but got 42"
(sys cFunction: 'NSMakeRect') value: 1 value: 2. "=> error: expects 4 argument(s) but got 2"
(sys cFunction: 'qsort' types: 'v^vQQ^?') valueWithArguments: {nil. 0. 0. nil}. "=> error: unsupported type (function pointer)"
(sys cFunction: 'strlen' types: 'Q(?=iq)') value: 1. "=> error: unsupported type (union)"

"C functions are globals: built-in table and declared functions by bare name (classes and globals win)"
NSMakeRect value: 0 value: 0 value: 10 value: 10. "=> (0@0 extent: 10@10)"
NSStringFromRect value: (1@2 extent: 3@4). "=> '{{1, 2}, {3, 4}}'"
NSMakeRect. "=> a CFunction(NSMakeRect '{CGRect={CGPoint=dd}{CGSize=dd}}dddd')"
NSStringFromClass value: NSArray. "=> 'NSArray'"
sqrt value: 16. "=> 4.0"
(sys cFunction: 'cbrt' types: 'dd') name. "=> 'cbrt'"
cbrt value: 27. "=> 3.0"
(sys cFunction: 'NSUserName' types: '@') == NSUserName. "=> true"
Smalltalk at: #NSWidth put: 'shadowed'.
NSWidth. "=> 'shadowed'"
Smalltalk removeKey: #NSWidth.
NSWidth value: (0@0 extent: 5@6). "=> 5.0"
NSString. "=> NSString"
NoSuchFunctionOrClassXyz. "=> error: undefined global 'NoSuchFunctionOrClassXyz'"
noSuchLowercaseXyz. "=> error: undefined variable 'noSuchLowercaseXyz'"
"Lowercase globals (set by host apps) are visible unless a workspace variable of that name is assigned"
Smalltalk at: #hostThing put: 42.
hostThing. "=> 42"
hostThing := 7.
hostThing. "=> 7"
(Smalltalk at: #hostThing). "=> 42"

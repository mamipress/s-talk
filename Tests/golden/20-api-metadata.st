"API metadata: SDK constants, enum cases, C functions and block signatures by name (DESIGN 3.7)."
| r re q ref f n timer |

"Enum cases and numeric constants are global names"
NSUTF8StringEncoding. "=> 4"
NSWindowStyleMaskTitled. "=> 1"
NSWindowStyleMaskResizable. "=> 8"
NSBackingStoreBuffered. "=> 2"
NSTextAlignmentCenter. "=> 1"
NSModalResponseOK. "=> 1"
NSAlertFirstButtonReturn. "=> 1000"
NSOrderedDescending. "=> 1"
NSNotFound. "=> 9223372036854775807"
NSIntegerMax = NSNotFound. "=> true"
M_PI. "=> 3.141592653589793"
NSTimeIntervalSince1970. "=> 978307200.0"
NSUIntegerMax. "=> 1.8446744073709552e+19" "(above the SmallInteger range: a Float)"

"Flags combine with | (and bitOr:); & tests them"
NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable. "=> 15"
(NSWindowStyleMaskTitled bitOr: NSWindowStyleMaskClosable). "=> 3"
15 & NSWindowStyleMaskResizable. "=> 8"
(6 & NSWindowStyleMaskTitled) = 0. "=> true"
true | false. "=> true"
3 | 1.5. "=> error: TypeMismatch"

"They are used like the numbers they stand for"
('héllo' dataUsingEncoding: NSUTF8StringEncoding) length. "=> 6"
(#(1 2 3) indexOfObject: 9) = NSNotFound. "=> true"
('abc' compare: 'abd') = NSOrderedAscending. "=> true"
('Hello' rangeOfString: 'hello' options: NSCaseInsensitiveSearch | NSBackwardsSearch). "=> (location: 0 length: 5)"

"Globals set by the user and workspace variables win; classes win too"
Smalltalk at: #NSUTF8StringEncoding put: 'mine'.
NSUTF8StringEncoding. "=> 'mine'"
Smalltalk removeKey: #NSUTF8StringEncoding.
NSUTF8StringEncoding. "=> 4"
kCFBooleanTrue. "=> true"
kCFBooleanTrue := 42.
kCFBooleanTrue. "=> 42"
NSString. "=> NSString"

"Exported constants are read from the loaded framework"
NSRunLoopCommonModes. "=> 'kCFRunLoopCommonModes'"
NSLocalizedDescriptionKey. "=> 'NSLocalizedDescription'"
NSZeroRect. "=> (0@0 extent: 0@0)"
CGRectZero = NSZeroRect. "=> true"
kCFCoreFoundationVersionNumber > 1000. "=> true"
kCFBooleanFalse. "=> false"
(NSDictionary dictionaryWithObject: 1 forKey: kCFBundleNameKey) allKeys. "=> #('CFBundleName')"
sys import: 'AppKit'.
NSFontAttributeName. "=> 'NSFont'"
NSForegroundColorAttributeName. "=> 'NSColor'"
NSWindowWillCloseNotification. "=> 'NSWindowWillCloseNotification'"
NSAppKitVersionNumber > 1000. "=> true"
(NSAttributedString alloc initWithString: 'x' attributes: #{NSFontAttributeName -> (NSFont systemFontOfSize: 12)}) length. "=> 1"

"C functions of the covered frameworks need no declaration"
cbrt value: 27. "=> 3.0"
hypot value: 3 value: 4. "=> 5.0"
(sys cFunction: 'fmod') value: 7 value: 4. "=> 3.0"
CFStringGetLength value: 'hello'. "=> 5" "(an object where a CF reference is expected)"
NSSwapShort value: 1. "=> error: inline"
CGRectIsEmpty value: CGRectZero. "=> true"
CGRectGetMaxX value: (1@2 extent: 30@40). "=> 31.0"
NSRectFill types. "=> 'v{CGRect={CGPoint=dd}{CGSize=dd}}'"
NSClassFromString value: 'NSArray'. "=> NSArray"
"sys cFunction:types: still overrides"
rint types. "=> 'dd'"
(sys cFunction: 'rint' types: 'ff') types. "=> 'ff'"
rint types. "=> 'ff'"
"Variadic functions outside the format table take their fixed arguments only"
CFStringCreateWithFormat valueWithArguments: {nil. nil. '%d'. 1}. "=> error: is variadic"

"Block signatures come from the metadata (no asBlock:)"
r := NSMutableArray new.
re := NSRegularExpression regularExpressionWithPattern: '[0-9]+' options: 0 error: nil.
re enumerateMatchesInString: 'a1b22' options: 0 range: {0. 5} usingBlock: [:m :flags :stop | r add: m range].
r. "=> #((location: 1 length: 1) (location: 3 length: 2))"
r := NSMutableArray new.
re enumerateMatchesInString: 'a1b22c333' options: 0 range: {0. 9} usingBlock: [:m :flags :stop | r add: m range length. stop value: true].
r. "=> #(1)"
r := NSMutableArray new.
'one two' enumerateSubstringsInRange: {0. 7} options: NSStringEnumerationByWords usingBlock: [:s :range :enclosing :stop | r add: s].
r. "=> #('one' 'two')"
r := NSMutableArray new.
(NSIndexSet indexSetWithIndexesInRange: {3. 2}) enumerateIndexesUsingBlock: [:i :stop | r add: i].
r. "=> #(3 4)"
(NSSet setWithArray: #(1 2 3)) enumerateObjectsUsingBlock: [:o :stop | r add: o]. "(NSSet and NSArray declare different blocks)"
r size. "=> 5"
#(3 1 2) sortedArrayUsingComparator: [:x :y | x compare: y]. "=> #(1 2 3)"
(NSMutableAttributedString alloc initWithString: 'abc') enumerateAttributesInRange: {0. 3} options: 0 usingBlock: [:attrs :range :stop | r add: range]. 
r last. "=> (location: 0 length: 3)"
n := 0.
timer := NSTimer scheduledTimerWithTimeInterval: 0.01 repeats: false block: [:t | n := n + 1].
sys runLoopFor: 0.1.
n. "=> 1"
"Constants and functions inside methods"
NSObject subclass: APIMetaProbe [
    mask [ ^ NSWindowStyleMaskTitled | NSWindowStyleMaskClosable ]
    truth [ ^ kCFBooleanTrue ]
    root: x [ ^ cbrt value: x ]
]
APIMetaProbe new mask. "=> 3"
APIMetaProbe new truth. "=> true"
(APIMetaProbe new root: 8). "=> 2.0"
"A block parameter of a C function"
r := NSMutableArray new.
q := dispatch_queue_create value: 'stalk.test' value: nil.
dispatch_sync value: q value: [r add: 'ran'].
sys runLoopFor: 0.1.
r. "=> #('ran')"
dispatch_async value: dispatch_get_main_queue value value: [r add: 'later'].
r size. "=> 1"
sys runLoopFor: 0.1.
r. "=> #('ran' 'later')"

"An unknown block type is an error, not a crash: blocks with arguments need asBlock:"
f := sys cFunction: 'notify_register_dispatch' types: 'I*^i@@?'.
ref := STRef new.
f valueWithArguments: {'com.mamipress.s-talk.test'. ref. q. [:token | r add: token]}. "=> error: the block type of this parameter is not known"
f valueWithArguments: {'com.mamipress.s-talk.test'. ref. q. [:token | r add: token] asBlock: 'v@?i'}. "=> 0"
(sys cFunction: 'notify_cancel' types: 'Ii') value: ref value. "=> 0"

"Exploring from the workspace"
sys apiNames: 'NSWindowStyleMaskT'. "=> #('NSWindowStyleMaskTexturedBackground' 'NSWindowStyleMaskTitled')"
(sys apiNames: 'NSStringFrom') includes: 'NSStringFromRect'. "=> true"
(sys apiNames: 'NoSuchPrefixXyz'). "=> #()"
sys apiInfo: 'NSUTF8StringEncoding'. "=> 'NSUTF8StringEncoding = 4 (enum, Foundation)'"
sys apiInfo: 'NSWindowStyleMaskTitled'. "=> 'NSWindowStyleMaskTitled = 1 (enum NSWindowStyleMask, AppKit)'"
sys apiInfo: 'NSNotFound'. "=> 'NSNotFound = 9223372036854775807 (constant, Foundation)'"
sys apiInfo: 'NSFontAttributeName'. "=>~ constant of type"
sys apiInfo: 'NSMaxRange'. "=>~ C function, Foundation"
sys apiInfo: 'enumerateMatchesInString:options:range:usingBlock:'. "=>~ argument 4: ''v@?@Q^B''"
sys apiInfo: 'NoSuchNameXyz'. "=> nil"

"Unknown names are still errors"
NSNoSuchConstantXyz. "=> error: undefined global 'NSNoSuchConstantXyz'"
kNoSuchConstantXyz. "=> error: undefined variable 'kNoSuchConstantXyz'"

"Chapter 10: using Cocoa (Foundation) classes.
 Run with:  stalk Examples/10_Cocoa/cocoa.st
 Only Foundation is used here, so the command-line tool can run it.
 The AppKit snippets of the chapter (windows, buttons, onAction:) need STalkApp."

| d now later f fm u ud r out err s path dirs loc style getuid |

"10.1 a keyword message is a Cocoa method name"
d := NSMutableDictionary new.
d setObject: 'Tokyo' forKey: 'city'.
Transcript showCr: (d objectForKey: 'city').
    "Tokyo"

"10.2 from Apple's documentation to s-talk"
Transcript showCr: ('ab' stringByAppendingString: 'cd').
    "abcd"
Transcript showCr:
    ('a-b-c' stringByReplacingOccurrencesOfString: '-' withString: '+').
    "a+b+c"
Transcript showCr: ('a,b,c' componentsSeparatedByString: ',') printString.
    "#('a' 'b' 'c')"
now := NSDate date.
later := now dateByAddingTimeInterval: 3600.
Transcript showCr: (later timeIntervalSinceDate: now) printString.
    "3600.0"
fm := NSFileManager defaultManager.
Transcript showCr: (fm fileExistsAtPath: '/System') printString.
    "true"
Transcript showCr:
    (fm contentsOfDirectoryAtPath: '/System/Library/CoreServices/Finder.app'
        error: nil) printString.
u := NSURL URLWithString: 'https://example.com/docs/index.html?q=1'.
Transcript showCr:
    u host , ' ' , u path , ' ' , u lastPathComponent , ' ' , u query.
ud := NSUserDefaults standardUserDefaults.
ud setObject: 'dark' forKey: 'stalkBookTheme'.
ud setInteger: 3 forKey: 'stalkBookCount'.
Transcript showCr: (ud stringForKey: 'stalkBookTheme') , ' '
    , (ud integerForKey: 'stalkBookCount') printString.
    "dark 3"
ud removeObjectForKey: 'stalkBookTheme'; removeObjectForKey: 'stalkBookCount'.

"10.3 creating objects"
Transcript showCr: NSMutableArray new printString.
    "#()"
Transcript showCr: (NSString alloc initWithString: 'abc').
Transcript showCr: (NSMutableString stringWithString: 'abc') , 'def'.
Transcript showCr:
    (NSString stringWithFormat: '%d items in %@' with: 3 with: 'cart').
f := NSDateFormatter new.
f setDateFormat: 'yyyy-MM-dd'.
f setTimeZone: (NSTimeZone timeZoneWithName: 'UTC').
Transcript showCr:
    (f stringFromDate: (NSDate dateWithTimeIntervalSince1970: 86400)).
    "1970-01-02"

"10.4 numbers, booleans, points, rectangles, ranges"
Transcript showCr: ('hello world' substringToIndex: 5).
    "hello"
Transcript showCr: ('hello world' hasPrefix: 'hello') printString.
    "true"
r := 'hello world' rangeOfString: 'world'.
Transcript showCr: r printString , ' ' , r location printString.
    "(location: 6 length: 5) 6"
Transcript showCr: ('hello world' substringWithRange: {6. 5}).
    "world"
r := 10@20 extent: 300@200.
Transcript showCr: r origin printString , ' ' , r size width printString.
    "10@20 300"
Transcript showCr: (NSStringFromRect value: r).
    "{{10, 20}, {300, 200}}"

"10.5 constants and enumerations are written by name"
Transcript showCr: NSUTF8StringEncoding printString.                            "4"
Transcript showCr:
    ('héllo' dataUsingEncoding: NSUTF8StringEncoding) length printString.
    "6"
Transcript showCr:
    ('héllo' dataUsingEncoding: NSUTF16StringEncoding) length printString.
    "12"
Transcript showCr:
    ('abc' compare: 'ABC' options: NSCaseInsensitiveSearch) printString.
    "0"
Transcript showCr: (('abc' compare: 'abd') = NSOrderedAscending) printString.
    "true"
style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
    | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
Transcript showCr:
    style printString , ' ' , (style & NSWindowStyleMaskResizable) printString.
    "15 8"
Transcript showCr: (sys apiNames: 'NSBackingStore') printString.
Transcript showCr: (sys apiInfo: 'NSWindowStyleMaskTitled').
    "NSWindowStyleMaskTitled = 1 (enum NSWindowStyleMask, AppKit)"
Transcript showCr: NSLocalizedDescriptionKey.
    "NSLocalizedDescription (a string constant)"
Transcript showCr:
    (('Hello' rangeOfString: 'xyz') location = NSNotFound) printString.
    "true (not found)"

"10.6 passing blocks"
out := NSMutableArray new.
#('a' 'b' 'c') enumerateObjectsUsingBlock: [:obj :idx :stop |
    out add: idx printString , ':' , obj].
Transcript showCr: out printString.
    "#('0:a' '1:b' '2:c')"
Transcript showCr: (#('pear' 'fig' 'banana') sortedArrayUsingComparator: [:a :b |
    a length compare: b length]) printString.
out := NSMutableArray new.
(NSRegularExpression regularExpressionWithPattern: '[0-9]+' options: 0 error: nil)
    enumerateMatchesInString: 'a1b22' options: 0 range: {0. 5}
    usingBlock: [:match :flags :stop | out add: match range location].
Transcript showCr: out printString.
    "#(1 3)"

"10.7 APIs that report an error"
s := [NSString stringWithContentsOfFile: '/no/such/file.txt'
        encoding: NSUTF8StringEncoding error: nil]
        on: CocoaError do: [:e | 'failed: ' , e nsError localizedDescription].
Transcript showCr: s.
err := STRef new.
s := NSString stringWithContentsOfFile: '/no/such/file.txt'
    encoding: NSUTF8StringEncoding error: err.
Transcript showCr: s printString , ' ' , err value code printString.
    "nil 260"
path := NSTemporaryDirectory value
    stringByAppendingPathComponent: 'stalk-book-ch10.txt'.
'こんにちは' writeToFile: path atomically: true
    encoding: NSUTF8StringEncoding error: nil.
Transcript showCr: (NSString stringWithContentsOfFile: path
    encoding: NSUTF8StringEncoding error: nil).
fm removeItemAtPath: path error: nil.

"10.8 frameworks and C functions"
Transcript showCr:
    (sqrt value: 16) printString , ' ' , (pow value: 2 value: 10) printString.
    "4.0 1024.0"
Transcript showCr: (cbrt value: 27) printString.
    "3.0 (no declaration needed)"
dirs := NSSearchPathForDirectoriesInDomains value: NSDocumentDirectory
    value: NSUserDomainMask value: false.
Transcript showCr: dirs first.
    "~/Documents"
getuid := sys cFunction: 'getuid' types: 'I'.
    "a function outside the SDK tables"
Transcript showCr: (getuid value > 0) printString.
    "true"
sys import: 'CoreLocation'.
loc := CLLocation alloc initWithLatitude: 35.68 longitude: 139.77.
Transcript showCr: ((loc distanceFromLocation:
    (CLLocation alloc initWithLatitude: 34.69 longitude: 135.50)) / 1000)
        rounded printString , ' km'.

"10.9 looking things up"
Transcript showCr: ('abc' respondsTo: #uppercaseString) printString.
    "true"
Transcript showCr: (sys methodTypes: #substringToIndex: for: 'abc').
    "@24@0:8Q16"

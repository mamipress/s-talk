"Criterion 3: Foundation classes can be called directly."
| a s d u f m set |

a := NSMutableArray new.
a addObject: 1.
a addObject: 'two'.
a count. "=> 2"
a objectAtIndex: 1. "=> 'two'"
a class == NSMutableArray. "=> false"
(a isKindOfClass: NSMutableArray). "=> true"
a. "=> #(1 'two')"

NSString stringWithFormat: 'plain'. "=> 'plain'"
NSString stringWithFormat: '%d + %d = %@' with: 2 with: 3 with: 5. "=> '2 + 3 = 5'"
NSString stringWithFormat: '%.2f|%5d|%-3s|' with: 3.14159 with: 42 with: 'ab'. "=> '3.14|   42|ab |'"
NSString stringWithFormat: '%@ and %@' with: #(1 2) with: nil. "=>~ and (null)"
NSString stringWithFormat: '%x %o %c %%' with: 255 with: 8 with: 65. "=> 'ff 10 A %'"
NSString stringWithFormat: '%d' with: 'oops'. "=> error: TypeMismatch"
NSString stringWithFormat: '%d %d' with: 1. "=> error: expects 2 argument(s) but 1 were given"
NSString stringWithFormat: '%d'. "=> error: expects 1 argument(s) but 0 were given"
(NSString alloc) initWithFormat: '%@-%@' with: 'a' with: 'b'. "=> 'a-b'"
s := NSMutableString new.
s appendFormat: '[%d]' with: 7; appendString: 'x'.
s. "=> '[7]x'"
NSArray arrayWithObjects: 1 with: 2 with: 3. "=> #(1 2 3)"
NSArray arrayWithObjects: 1 with: nil. "=> error: nil cannot be passed"
NSDictionary dictionaryWithObjectsAndKeys: 1 with: 'one' with: 2 with: 'two'. "=> #{'one' -> 1. 'two' -> 2}"

d := NSDate date.
(d isKindOfClass: NSDate). "=> true"
(d timeIntervalSinceNow) < 1. "=> true"
(NSDate dateWithTimeIntervalSince1970: 0) timeIntervalSince1970. "=> 0.0"
(NSDate distantFuture) compare: d. "=> 1"

u := NSURL URLWithString: 'https://example.com/a/b?q=1'.
u host. "=> 'example.com'"
u path. "=> '/a/b'"
u query. "=> 'q=1'"
u scheme. "=> 'https'"
(u URLByAppendingPathComponent: 'c') absoluteString. "=> 'https://example.com/a/b/c?q=1'"

'hello world' uppercaseString. "=> 'HELLO WORLD'"
'hello world' length. "=> 11"
('hello world' componentsSeparatedByString: ' ') count. "=> 2"
'hello' stringByAppendingString: '!'. "=> 'hello!'"
('a-b-c' stringByReplacingOccurrencesOfString: '-' withString: '+'). "=> 'a+b+c'"
'  trim  ' stringByTrimmingCharactersInSet: NSCharacterSet whitespaceCharacterSet. "=> 'trim'"
'42' integerValue + 1. "=> 43"
'abc' hasPrefix: 'ab'. "=> true"

(NSNumber numberWithInteger: 5) integerValue. "=> 5"
NSNumber numberWithDouble: 2.5. "=> 2.5"
NSNumber numberWithBool: true. "=> true"

m := NSMutableDictionary dictionary.
m setObject: 'v' forKey: 'k'.
m objectForKey: 'k'. "=> 'v'"
m objectForKey: 'missing'. "=> nil"
m count. "=> 1"
m. "=> #{'k' -> 'v'}"

set := NSMutableSet set.
set addObject: 1; addObject: 1; addObject: 2.
set count. "=> 2"
set. "=> a Set(1 2)"

f := NSFileManager defaultManager.
f fileExistsAtPath: '/System'. "=> true"
f fileExistsAtPath: '/definitely/not/here'. "=> false"
(NSProcessInfo processInfo processIdentifier) > 0. "=> true"
NSProcessInfo processInfo processName. "=> 'stalk-test'"

(NSString class) == NSString class. "=> true"
NSString name. "=> 'NSString'"
NSString superclass. "=> NSObject"
NSObject new respondsToSelector: #description. "=> true"
(NSArray new) isEqual: #(). "=> true"
(NSSortDescriptor sortDescriptorWithKey: 'length' ascending: true) key. "=> 'length'"
(#('ccc' 'a' 'bb') sortedArrayUsingDescriptors: {NSSortDescriptor sortDescriptorWithKey: 'length' ascending: true}). "=> #('a' 'bb' 'ccc')"
(NSPredicate predicateWithFormat: 'SELF > %@' with: 2) evaluateWithObject: 5. "=> true"
#(1 5 3) filteredArrayUsingPredicate: (NSPredicate predicateWithFormat: 'SELF >= %d' with: 3). "=> #(5 3)"
(#(1 2 3) valueForKey: 'stringValue'). "=> #('1' '2' '3')"
(#(1 2 3) valueForKeyPath: '@sum.self'). "=> 6.0" "(an NSDecimalNumber, printed as a float)"

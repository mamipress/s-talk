"Criterion 7: NSError ** arguments are converted automatically."
| r err ok path |

"Passing nil for error: raises a CocoaError when the call fails"
NSString stringWithContentsOfFile: '/no/such/file.txt' encoding: 4 error: nil. "=> error: CocoaError"
[NSString stringWithContentsOfFile: '/no/such/file.txt' encoding: 4 error: nil] on: CocoaError do: [:e | e nsError code]. "=> 260"
[NSString stringWithContentsOfFile: '/no/such/file.txt' encoding: 4 error: nil] on: Error do: [:e | e nsError domain]. "=> 'NSCocoaErrorDomain'"
[NSString stringWithContentsOfFile: '/no/such/file.txt' encoding: 4 error: nil] on: Error do: [:e | e messageText]. "=>~ NSCocoaErrorDomain code 260"

"BOOL-returning methods"
[NSFileManager defaultManager removeItemAtPath: '/no/such/dir/x' error: nil] on: CocoaError do: [:e | 'failed: ' , e nsError code printString]. "=> 'failed: 4'"

"Successful calls return normally"
(NSString stringWithContentsOfFile: '/System/Library/CoreServices/SystemVersion.plist' encoding: 4 error: nil) size > 0. "=> true"
(NSFileManager defaultManager contentsOfDirectoryAtPath: '/System' error: nil) count > 0. "=> true"

"Passing a Ref stores the error instead of raising"
err := STRef new.
r := NSString stringWithContentsOfFile: '/no/such/file.txt' encoding: 4 error: err.
r. "=> nil"
err value code. "=> 260"
err value class. "=>~ Error"

err := STRef new.
ok := NSFileManager defaultManager removeItemAtPath: '/no/such/dir/x' error: err.
ok. "=> false"
err value domain. "=> 'NSCocoaErrorDomain'"

"Writing and reading back through NSError-taking APIs"
path := (sys cFunction: 'NSTemporaryDirectory') value stringByAppendingPathComponent: 'stalk-golden-07.txt'.
'written by s-talk' writeToFile: path atomically: true encoding: 4 error: nil. "=> true"
NSString stringWithContentsOfFile: path encoding: 4 error: nil. "=> 'written by s-talk'"
NSFileManager defaultManager removeItemAtPath: path error: nil. "=> true"
NSFileManager defaultManager removeItemAtPath: path error: nil. "=> error: CocoaError"

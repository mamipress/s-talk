"Chapter 19: reading and writing files.
 Run with:  .build/debug/stalk Examples/19_FileIO/fileio.st
 Everything is written below a temporary directory, which is removed at the end."

| fm dir path text err ok list data json back plistPath plist isDir attrs handle
  docs support appDir show missing |

NSObject subclass: JSONStore [
    "Saves an array or a dictionary as a JSON file and loads it back
     (compare localStorage + JSON.stringify).
     Both raise a CocoaError when the file or the JSON is bad."

    JSONStore class >> save: anObject to: aPath [
        | data |
        data := NSJSONSerialization dataWithJSONObject: anObject
            options: NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
            error: nil.
        ^ data writeToFile: aPath options: NSDataWritingAtomic error: nil
    ]

    JSONStore class >> load: aPath [
        | data |
        data := NSData dataWithContentsOfFile: aPath options: 0 error: nil.
        ^ NSJSONSerialization JSONObjectWithData: data
            options: NSJSONReadingMutableContainers error: nil
    ]
]

show := [:label :value | Transcript showCr: label , ' -> ' , value printString].

fm := NSFileManager defaultManager.
dir := NSTemporaryDirectory value stringByAppendingPathComponent: 's-talk-ch19'.
fm createDirectoryAtPath: dir withIntermediateDirectories: true
    attributes: nil error: nil.

"--- 19.1 writing and reading a string ---"
path := dir stringByAppendingPathComponent: 'hello.txt'.
ok := 'Hello, file
second line' writeToFile: path atomically: true
    encoding: NSUTF8StringEncoding error: nil.
show value: 'write' value: ok.
text := NSString stringWithContentsOfFile: path
    encoding: NSUTF8StringEncoding error: nil.
show value: 'read' value: text.
show value: 'lines' value: text lines.
show value: 'exists' value: (fm fileExistsAtPath: path).

"Appending needs a file handle."
handle := NSFileHandle fileHandleForWritingAtPath: path.
handle seekToEndOfFile.
handle writeData: ('
third line' dataUsingEncoding: NSUTF8StringEncoding).
handle closeFile.
show value: 'after append' value: (NSString stringWithContentsOfFile: path
    encoding: NSUTF8StringEncoding error: nil) lines.

"Paths are strings."
show value: 'lastPathComponent' value: path lastPathComponent.
show value: 'pathExtension' value: path pathExtension.
show value: 'parent'
    value: path stringByDeletingLastPathComponent lastPathComponent.

"--- 19.2 failures ---"
"error: nil raises a CocoaError."
missing := dir , '/missing.txt'.
text := [NSString stringWithContentsOfFile: missing
            encoding: NSUTF8StringEncoding error: nil]
    on: CocoaError do: [:e | show value: 'CocoaError' value: e messageText. ''].
show value: 'fallback' value: text.
show value: 'code' value: ([NSString stringWithContentsOfFile: missing
        encoding: NSUTF8StringEncoding error: nil]
    on: CocoaError do: [:e | e nsError code]).
show value: 'description' value: ([NSString stringWithContentsOfFile: missing
        encoding: NSUTF8StringEncoding error: nil]
    on: CocoaError do: [:e | e nsError localizedDescription]).
show value: 'write error' value: (['x' writeToFile: '/no/such/dir/a.txt'
        atomically: true encoding: NSUTF8StringEncoding error: nil]
    on: CocoaError do: [:e | e nsError code]).

"error: aRef stores the NSError instead of raising."
err := STRef new.
text := NSString stringWithContentsOfFile: missing
    encoding: NSUTF8StringEncoding error: err.
show value: 'result with STRef' value: text.
show value: 'err value code' value: err value code.
err := STRef new.
text := NSString stringWithContentsOfFile: path
    encoding: NSUTF8StringEncoding error: err.
show value: 'err value after success' value: err value.

"--- 19.3 arrays and dictionaries: JSON ---"
list := #{'title' -> 'Shopping'. 'items' -> {'milk'. 'eggs'}. 'count' -> 2.
          'price' -> 1.5. 'done' -> false. 'note' -> nil}.
show value: 'valid JSON object'
    value: (NSJSONSerialization isValidJSONObject: list).
data := NSJSONSerialization dataWithJSONObject: list
    options: NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error: nil.
json := NSString alloc initWithData: data encoding: NSUTF8StringEncoding.
Transcript showCr: json.
data := json dataUsingEncoding: NSUTF8StringEncoding.
back := NSJSONSerialization JSONObjectWithData: data options: 0 error: nil.
show value: 'parsed' value: back.
show value: 'equal' value: back = list.
show value: 'count' value: (back at: 'count') + 1.
show value: 'done' value: ((back at: 'done') ifTrue: ['yes'] ifFalse: ['no']).
show value: 'note' value: (back at: 'note').
show value: 'immutable'
    value: ([back at: 'count' put: 3] on: Error do: [:e | e messageText]).
back := NSJSONSerialization JSONObjectWithData: data
    options: NSJSONReadingMutableContainers error: nil.
back at: 'count' put: 3.
(back at: 'items') add: 'bread'.
show value: 'mutable' value: back.

"What JSON cannot hold."
show value: 'date is valid'
    value: (NSJSONSerialization isValidJSONObject: #{'when' -> NSDate date}).
show value: 'symbol key is valid'
    value: (NSJSONSerialization isValidJSONObject: #{#a -> 1}).
show value: 'date' value: ([NSJSONSerialization
        dataWithJSONObject: #{'when' -> NSDate date} options: 0 error: nil]
    on: ObjCException do: [:e | e messageText]).
show value: 'bad JSON' value: ([NSJSONSerialization
        JSONObjectWithData: ('{"a": ' dataUsingEncoding: NSUTF8StringEncoding)
        options: 0 error: nil]
    on: CocoaError do: [:e | e nsError code]).

"The helper class at the top of this file."
path := dir stringByAppendingPathComponent: 'list.json'.
JSONStore save: list to: path.
back := JSONStore load: path.
show value: 'JSONStore' value: (back at: 'items').
show value: 'JSONStore missing' value: ([JSONStore load: dir , '/none.json']
    on: CocoaError do: [:e | e nsError code]).

"--- 19.3 property lists ---"
plistPath := dir stringByAppendingPathComponent: 'list.plist'.
plist := #{'title' -> 'Shopping'. 'items' -> {'milk'. 'eggs'}. 'count' -> 2.
           'done' -> false. 'when' -> (NSDate dateWithTimeIntervalSince1970: 0)}.
show value: 'plist write' value: (plist writeToFile: plistPath atomically: true).
Transcript showCr: (NSString stringWithContentsOfFile: plistPath
    encoding: NSUTF8StringEncoding error: nil).
back := NSDictionary dictionaryWithContentsOfFile: plistPath.
show value: 'plist read' value: back.
show value: 'plist date' value: ((back at: 'when') isKindOfClass: NSDate).
show value: 'plist with nil'
    value: (#{'note' -> nil} writeToFile: plistPath atomically: true).
show value: 'plist missing'
    value: (NSDictionary dictionaryWithContentsOfFile: dir , '/none.plist').
show value: 'array plist'
    value: ({1. 'two'. 3.5} writeToFile: plistPath atomically: true).
show value: 'array back' value: (NSArray arrayWithContentsOfFile: plistPath).

"--- 19.5 NSFileManager and where to save ---"
show value: 'contents' value: ((fm contentsOfDirectoryAtPath: dir error: nil)
    sortedArrayUsingSelector: #compare:).
fm copyItemAtPath: path toPath: dir , '/copy.json' error: nil.
fm moveItemAtPath: dir , '/copy.json' toPath: dir , '/renamed.json' error: nil.
show value: 'renamed exists'
    value: (fm fileExistsAtPath: dir , '/renamed.json').
show value: 'copy onto existing'
    value: ([fm copyItemAtPath: path toPath: dir , '/renamed.json' error: nil]
        on: CocoaError do: [:e | e nsError code]).
fm removeItemAtPath: dir , '/renamed.json' error: nil.
isDir := STRef new.
fm fileExistsAtPath: dir isDirectory: isDir.
show value: 'is directory' value: isDir value.
attrs := fm attributesOfItemAtPath: path error: nil.
show value: 'size' value: (attrs at: NSFileSize) > 0.
show value: 'modified'
    value: ((attrs at: NSFileModificationDate) isKindOfClass: NSDate).

"Standard places, asked from the file manager."
docs := (fm URLsForDirectory: NSDocumentDirectory inDomains: NSUserDomainMask)
    first path.
support := (fm URLsForDirectory: NSApplicationSupportDirectory
    inDomains: NSUserDomainMask) first path.
show value: 'documents' value: docs lastPathComponent.
show value: 'support' value: support lastPathComponent.
show value: 'home'
    value: (NSHomeDirectory value = docs stringByDeletingLastPathComponent).
show value: 'tilde'
    value: ('~/Documents' stringByExpandingTildeInPath = docs).
"An application keeps its own files in a folder of its own (not created here)."
appDir := support stringByAppendingPathComponent: 'Memo'.
show value: 'app folder' value: appDir lastPathComponent.

"--- clean up ---"
show value: 'removed' value: (fm removeItemAtPath: dir error: nil).
show value: 'gone' value: (fm fileExistsAtPath: dir) not.

"Chapter 22: a catalogue of common errors.
 Every error is caught and its class and message are printed,
 so the file runs to the end:
     .build/debug/stalk Examples/22_Debugging/errors.st"

NSObject subclass: ErrorDemo [
    "Runs a block and prints the error it raises."
    ErrorDemo class >> show: label do: aBlock [
        | text |
        text := [aBlock value. 'no error'] on: Error do: [:e | e description].
        Transcript showCr: label; showCr: '    ' , text
    ]
]

"1. A message to nil."
ErrorDemo show: '1. message to nil' do: [ | label | label setStringValue: 'Hello' ].

"2. Indices are 0-based: the last index of 3 elements is 2."
ErrorDemo show: '2. index out of bounds' do: [ #(10 20 30) at: 3 ].

"3. A misspelled selector (with and without a suggestion)."
ErrorDemo show: '3a. not understood, with a suggestion' do: [ 'abc' lenght ].
ErrorDemo show: '3b. not understood, no suggestion' do: [ 3 fooBar ].

"4. An argument of the wrong type."
ErrorDemo show: '4a. wrong argument type (Cocoa method)'
    do: [ 'abc' characterAtIndex: 'x' ].
ErrorDemo show: '4b. wrong argument type (arithmetic)' do: [ 3 + 'a' ].
"    A block with arguments passed to an API whose block type is not in the bundled
    SDK metadata (HealthKit is not covered).
    The call is refused before it reaches the framework."
ErrorDemo show: '4c. block of unknown type' do: [
    sys import: 'HealthKit'.
    (NSClassFromString value: 'HKHealthStore') new
        requestAuthorizationToShareTypes: nil readTypes: NSSet set
        completion: [:ok :error | ok] ].
"    Where the type is known, no asBlock: is needed;
    sys apiInfo: shows what s-talk knows."
ErrorDemo show: '4d. block of known type' do: [
    #(1 2 3) enumerateObjectsUsingBlock: [:each :index :stop | each] ].
Transcript showCr: '    ' , (sys apiInfo: 'enumerateObjectsUsingBlock:').
Transcript showCr: '    ' , (sys apiInfo: 'NSUTF8StringEncoding').
Transcript showCr: '    ' , (sys apiNames: 'NSAlertF') printString.

"5. Assigning to an undeclared variable inside a method is a compile-time error.
    The definition is compiled from a string here
    so that this file itself still loads."
ErrorDemo show: '5. undeclared variable in a method' do: [
    sys evaluate: 'NSObject subclass: Broken [ total [ sum := 0. ^ sum ] ]' ].

"6. Division by zero."
ErrorDemo show: '6. division by zero' do: [ 10 / 0 ].

"7. A missing dictionary key."
ErrorDemo show: '7. key not found' do: [ #{#apple -> 100} at: #orange ].

"8. A Cocoa API that reports an NSError (error: nil turns it into a CocoaError)."
ErrorDemo show: '8. CocoaError' do: [
    NSString stringWithContentsOfFile: '/no/such/file.txt'
        encoding: NSUTF8StringEncoding error: nil ].

"9. An Objective-C exception raised inside Cocoa."
ErrorDemo show: '9a. ObjC exception (index)' do: [ NSArray new objectAtIndex: 5 ].
ErrorDemo show: '9b. ObjC exception (wrong object)'
    do: [ 'abc' stringByAppendingString: 42 ].

"Others that beginners meet."
ErrorDemo show: '10. undefined variable' do: [ sys evaluate: 'undefinedThing foo' ].
ErrorDemo show: '11. undefined class name' do: [ sys evaluate: 'Foo new' ].
ErrorDemo show: '12. wrong number of block arguments' do: [ [:a | a] value ].
ErrorDemo show: '13. syntax error' do: [ sys evaluate: '3 + ' ].

"Reading a backtrace: the first line is where the error happened,
 the lines below are the callers."
NSObject subclass: Cart [
    | prices |
    init [ super init. prices := #(120 80 300). ^ self ]
    priceAt: index [ ^ prices at: index ]
    total [
        | sum |
        sum := 0.
        "bug: should be 0 to: size - 1"
        1 to: prices size do: [:i | sum := sum + (self priceAt: i)].
        ^ sum
    ]
    fixedTotal [ ^ prices inject: 0 into: [:sum :each | sum + each] ]
]
Transcript showCr: '14. backtrace'.
[Cart new total] on: Error do: [:e |
    Transcript showCr: '    ' , e description.
    Transcript showCr: e backtrace].
Transcript showCr: Cart new fixedTotal printString.                        "500"

"The fixes."
Transcript showCr: '--- fixed ---'.
Transcript showCr: (#(10 20 30) at: 2) printString.                       "30"
Transcript showCr: #(10 20 30) last printString.                          "30"
Transcript showCr: 'abc' length printString.                              "3"
Transcript showCr: ('abc' characterAtIndex: 0) printString.               "97"
Transcript showCr: (3 + 'a' length) printString.                          "4"
Transcript showCr: ([10 / 0] on: ZeroDivide do: [:e | 0]) printString.    "0"
Transcript showCr: (#{#apple -> 100} at: #orange ifAbsent: [0]) printString.   "0"
Transcript showCr: ('abc' stringByAppendingString: 42 printString).       "abc42"
Transcript showCr: (nil ifNil: ['(none)']).                               "(none)"

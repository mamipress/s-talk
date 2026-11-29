"Stage 3: Objective-C calling Smalltalk methods through their IMPs (libffi closures)."

NSObject subclass: GPoint [
    | x y |
    <protocol: NSCopying>
    GPoint class >> x: ax y: ay [ ^ self new setX: ax y: ay ]
    setX: ax y: ay [ x := ax. y := ay ]
    x [ ^ x ]
    y [ ^ y ]
    description [ ^ 'GPoint(' , x printString , ', ' , y printString , ')' ]
    isEqual: other [ ^ (other isKindOf: GPoint) and: [x = other x and: [y = other y]] ]
    hash [ ^ (x * 31) + y ]
    compare: other [
        <types: 'q@:@'>
        ^ x < other x ifTrue: [-1] ifFalse: [x > other x ifTrue: [1] ifFalse: [0]]
    ]
    copyWithZone: zone [ ^ GPoint x: x y: y ]
    ratio [ <types: 'd@:'> ^ x / 4 ]
    isBig: n [ <types: 'B@:q'> ^ n > 10 ]
    rectAt: p side: n [ <types: '{CGRect={CGPoint=dd}{CGSize=dd}}@:{CGPoint=dd}q'> ^ p extent: n @ n ]
    badRatio [ <types: 'd@:'> ^ 'not a number' ]
    shout: s [ ^ s uppercaseString ]
]
"=> GPoint"

p := GPoint x: 3 y: 4.
"performSelector: goes through the ObjC runtime to the Smalltalk method."
(p performSelector: #description).                      "=> 'GPoint(3, 4)'"
(p performSelector: #shout: withObject: 'hi').          "=> 'HI'"
"description is used by %@ and by printString."
NSString stringWithFormat: 'p = %@' with: p.            "=> 'p = GPoint(3, 4)'"
p printString.                                          "=> 'GPoint(3, 4)'"
"KVC reads and writes slots."
p valueForKey: 'x'.                                     "=> 3"
p setValue: 30 forKey: 'x'.
p x.                                                    "=> 30"
p setValue: 3 forKey: 'x'.
(p valueForKey: 'nope') .                               "=> error: valueForUndefinedKey"
{p. GPoint x: 1 y: 1} valueForKey: 'y'.               "=> #(4 1)"
"Each instance variable gets a KVC setter setX: unless a method of that name exists (nib outlets use setters)."
p setY: 40.
p y.                                                    "=> 40"
(p respondsToSelector: #setX:).                         "=> true"
p setY: 4.
"isEqual: / hash are used by NSSet and NSDictionary."
(NSSet setWithArray: {p. GPoint x: 3 y: 4. GPoint x: 5 y: 5}) count.    "=> 2"
d := NSMutableDictionary new.
d setObject: 'three-four' forKey: (GPoint x: 3 y: 4).
d objectForKey: p.                                      "=> 'three-four'"
"compare: (declared q@:@) is used by sortedArrayUsingSelector:."
(({GPoint x: 9 y: 0. GPoint x: 2 y: 0. GPoint x: 5 y: 0} sortedArrayUsingSelector: #compare:) collect: [:e | e x]).    "=> #(2 5 9)"
"NSCopying copyWithZone: (+1 result) through -copy."
c := p copy.
c == p.                                                 "=> false"
c = p.                                                  "=> true"
"Typed methods called through the ObjC runtime: double, BOOL, struct argument and result."
sys methodTypes: #ratio for: p.                         "=>~ d"
sys objcSend: #ratio to: p withArguments: #().          "=> 0.75"
sys objcSend: #isBig: to: p withArguments: #(20).       "=> true"
sys objcSend: #isBig: to: p withArguments: #(2).        "=> false"
sys objcSend: #rectAt:side: to: p withArguments: {1@2. 5}.    "=> (1@2 extent: 5@5)"
"Smalltalk-to-Smalltalk sends do not marshal: the declared type does not apply."
p badRatio.                                             "=> 'not a number'"
"Through the runtime a result that does not convert is an error (pending unwind inside our own call)."
sys objcSend: #badRatio to: p withArguments: #().       "=> error: expects double"
"Protocol-typed method: NSTableViewDataSource numberOfRowsInTableView: answers an NSInteger."
sys import: 'AppKit'.
NSObject subclass: GSource [
    <protocol: NSTableViewDataSource>
    numberOfRowsInTableView: tv [ ^ 3 ]
    tableView: tv objectValueForTableColumn: col row: row [ ^ 'row ' , row printString ]
]
"=> GSource"
sys methodTypes: #numberOfRowsInTableView: for: GSource new.     "=>~ q"
sys objcSend: #numberOfRowsInTableView: to: GSource new withArguments: {nil}.    "=> 3"
sys objcSend: #tableView:objectValueForTableColumn:row: to: GSource new withArguments: {nil. nil. 2}.    "=> 'row 2'"
(GSource new conformsToProtocol: ((sys cFunction: 'NSProtocolFromString' types: '@@') value: 'NSTableViewDataSource')).    "=> true"

"KVO: an observer sees slot assignments made by Smalltalk code."
NSObject subclass: GModel [
    | count |
    init [ super init. count := 0. ^ self ]
    increment [ count := count + 1 ]
    count [ ^ count ]
]
NSObject subclass: GObserver [
    | seen |
    init [ super init. seen := NSMutableArray new. ^ self ]
    seen [ ^ seen ]
    observeValueForKeyPath: path ofObject: obj change: change context: ctx [
        seen add: path , '=' , (change objectForKey: 'new') printString
    ]
]
m := GModel new.
o := GObserver new.
m addObserver: o forKeyPath: 'count' options: 1 context: nil.
m increment; increment.
o seen.                                                 "=> #('count=1' 'count=2')"
m removeObserver: o forKeyPath: 'count'.
m increment.
o seen size.                                            "=> 2"
m count.                                                "=> 3"

"Errors inside methods called from ObjC unwind to the caller (pending unwind); ensure: runs."
NSObject subclass: GThrower [
    | log |
    log [ ^ log ifNil: [log := NSMutableArray new] ]
    boom [ [1 / 0] ensure: [self log add: #ensured]. ^ #unreached ]
    escape: aBlock [ #(1 2 3) enumerateObjectsUsingBlock: [:e :i :stop | e = 2 ifTrue: [^ e * 100]]. ^ #none ]
]
t := GThrower new.
[sys objcSend: #boom to: t withArguments: #()] on: ZeroDivide do: [:e | e messageText].   "=> 'division by zero'"
t log.                                                  "=> #(#ensured)"
(t performSelector: #boom) .                            "=> error: ZeroDivide"
t escape: nil.                                          "=> 200"
"A timer calls the method from the run loop (no s-talk call outside): the error handler gets the error."
NSTimer scheduledTimerWithTimeInterval: 0 target: t selector: #boom userInfo: nil repeats: false.
sys runLoopFor: 0.05.                                   "=> handled: ZeroDivide"

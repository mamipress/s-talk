"Stage 3: class definitions in the language (DESIGN 2.2 / 3.4)."

NSObject subclass: GAnimal [
    "An animal. Instance variables live in a slot dictionary."
    | name sound |
    Count := 0.

    GAnimal class >> named: aString [ ^ self new setName: aString ]
    GAnimal class >> count [ ^ Count ]

    init [ super init. Count := Count + 1. sound := 'generic noise'. ^ self ]
    setName: aString [ name := aString ]
    name [ ^ name ]
    speak [ ^ name , ' says ' , self sound ]
    sound [ ^ sound ]
    describe [ ^ self class name , ': ' , self speak ]
]
"=> GAnimal"

GAnimal subclass: GDog [
    | tricks |
    init [ super init. tricks := NSMutableArray new. ^ self ]
    sound [ ^ 'Woof' ]
    learn: aTrick [ tricks add: aTrick ]
    tricks [ ^ tricks ]
    speak [ ^ super speak , '!' ]
]
"=> GDog"

GAnimal subclass: GCat [
    sound [ ^ 'Meow' ]
]
"=> GCat"

a := GAnimal named: 'Thing'.
a name.                                  "=> 'Thing'"
a speak.                                 "=> 'Thing says generic noise'"
d := GDog named: 'Rex'.
d speak.                                 "=> 'Rex says Woof!'"
(GCat named: 'Tom') describe.            "=> 'GCat: Tom says Meow'"
"Polymorphism: the same message, different classes."
({a. d. GCat named: 'Kit'} collect: [:x | x sound]).    "=> #('generic noise' 'Woof' 'Meow')"
d learn: 'sit'; learn: 'roll'.
d tricks.                                "=> #('sit' 'roll')"
GAnimal count.                           "=> 4"
GDog count.                              "=> 4"
d isKindOf: GAnimal.                     "=> true"
(d respondsTo: #learn:).                 "=> true"
(a respondsTo: #learn:).                 "=> false"
d class superclass.                      "=> GAnimal"
GDog new isKindOf: NSObject.             "=> true"
"Unset slots are nil."
GAnimal new name.                        "=> nil"

"Binary and keyword methods, non-local return from a block inside a method, default ^ self."
NSObject subclass: GVec [
    | x y |
    GVec class >> x: ax y: ay [ ^ self new setX: ax y: ay ]
    setX: ax y: ay [ x := ax. y := ay ]
    x [ ^ x ]
    y [ ^ y ]
    + other [ ^ GVec x: x + other x y: y + other y ]
    = other [ ^ (other isKindOf: GVec) and: [x = other x and: [y = other y]] ]
    printOn [ ^ x printString , '@' , y printString ]
    firstNegativeIn: aCollection [
        aCollection do: [:e | e < 0 ifTrue: [^ e]].
        ^ nil
    ]
    deepFind: aCollection [
        ^ aCollection detect: [:e | e > 10] ifNone: [^ #none]
    ]
    noReturn [ x := 99 ]
    withEnsure: log [ [^ #body] ensure: [log add: #ensured] ]
]
"=> GVec"
v := (GVec x: 1 y: 2) + (GVec x: 10 y: 20).
v printOn.                               "=> '11@22'"
v = (GVec x: 11 y: 22).                  "=> true"
v = 3.                                   "=> false"
v firstNegativeIn: #(3 4 -5 6 -7).       "=> -5"
v firstNegativeIn: #(1 2).               "=> nil"
v deepFind: #(1 2 3).                    "=> #none"
v deepFind: #(1 20 3).                   "=> 20"
(v noReturn) == v.                       "=> true"
v x.                                     "=> 99"
log := NSMutableArray new.
v withEnsure: log.                       "=> #body"
log.                                     "=> #(#ensured)"

"super to an ObjC superclass: description via NSObject, then overridden."
NSObject subclass: GDescribed [
    description [ ^ 'Described<' , super description size printString , '>' ]
    hash [ ^ 7 ]
]
"=> GDescribed"
(GDescribed new printString beginsWith: 'Described<').     "=> true"
GDescribed new hash.                     "=> 7"

"Class variables are shared by the class side, the instance side and subclasses."
NSObject subclass: GRegistry [
    Items := nil.
    GRegistry class >> items [ ^ Items ifNil: [Items := NSMutableArray new] ]
    register [ self class items add: self printString size ]
]
GRegistry subclass: GSubRegistry [
    peek [ ^ Items ]
]
GRegistry new register.
GSubRegistry new peek size.              "=> 1"

"Errors inside methods carry a backtrace with the method name."
NSObject subclass: GFails [
    boom [ ^ 1 / 0 ]
    outer [ ^ self boom ]
]
GFails new outer.                        "=> error: ZeroDivide"
[GFails new outer] on: ZeroDivide do: [:e | (e backtrace includesSubstring: 'GFails>>boom') ].   "=> true"
"self in a class method is the class; methods without ^ answer self."
GFails new boom2.                        "=> error: does not understand #boom2"

"Class-side new overridden with super new (+1 result through the ObjC path too)."
NSObject subclass: GMade [
    | tag |
    Made := 0.
    GMade class >> new [ Made := Made + 1. ^ super new setTag: Made ]
    GMade class >> made [ ^ Made ]
    setTag: t [ tag := t ]
    tag [ ^ tag ]
]
GMade new tag.                           "=> 1"
(sys objcSend: #new to: GMade withArguments: #()) tag.    "=> 2"
(NSArray arrayWithObject: GMade new) count.              "=> 1"
GMade made.                              "=> 3"

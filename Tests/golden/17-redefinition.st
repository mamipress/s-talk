"Stage 3: redefinition swaps the method table; existing instances get the new behaviour at once."

NSObject subclass: GLive [
    | a b |
    Hits := 0.
    setA: x b: y [ a := x. b := y ]
    value [ ^ 1 ]
    sum [ ^ a + b ]
    old [ ^ #old ]
    description [ ^ 'a GLive' ]
    hit [ Hits := Hits + 1. ^ Hits ]
]
GLive subclass: GLiveSub [
    | c |
    setC: x [ c := x ]
    total [ ^ self sum + c ]
]
r := GLive new.
r setA: 1 b: 2.
s := GLiveSub new.
s setA: 10 b: 20; setC: 300.
r value.                                  "=> 1"
r hit. r hit.                             "=> 2"
s total.                                  "=> 330"
r printString.                            "=> 'a GLive'"

"Redefine: change a method, add a method, remove two, add an instance variable in the middle."
NSObject subclass: GLive [
    | a extra b |
    Hits := 1000.
    setA: x b: y [ a := x. b := y ]
    value [ ^ 2 ]
    sum [ ^ a + b + (extra ifNil: [0]) ]
    extra: x [ extra := x ]
    added [ ^ #added ]
    hit [ Hits := Hits + 1. ^ Hits ]
]
"=> GLive"
r value.                                  "=> 2"
r added.                                  "=> #added"
r sum.                                    "=> 3"
r extra: 100.
r sum.                                    "=> 103"
"Class variables keep their values (the initializer only runs for new variables)."
r hit.                                    "=> 3"
"The removed method is gone for Smalltalk and for ObjC (respondsToSelector: is NO)."
r old.                                    "=> error: does not understand #old"
(r respondsToSelector: #old).             "=> false"
(r performSelector: #old).                "=> error: does not understand #old"
"A removed override falls back to the superclass implementation (NSObject -description)."
(r respondsToSelector: #description).     "=> true"
(r printString beginsWith: '<GLive').     "=> true"
"Subclasses are recompiled against the new layout of inherited instance variables."
s total.                                  "=> 330"
s extra: 4000.
s total.                                  "=> 4330"
s setC: 5.
s total.                                  "=> 4035"
GLive new respondsToSelector: #added.     "=> true"

"Removing an instance variable keeps the others."
NSObject subclass: GLive [
    | b |
    value [ ^ 3 ]
    bValue [ ^ b ]
]
r bValue.                                 "=> 2"
r value.                                  "=> 3"
r sum.                                    "=> error: does not understand #sum"

"Changing the superclass is an error that asks for a restart; the class stays as it was."
NSArray subclass: GLive [ value [ ^ 4 ] ]
"=> error: requires restarting"
r value.                                  "=> 3"
"Changing the type signature of an existing method is an error too."
NSObject subclass: GLive [ | b | value [ <types: 'q@:'> ^ 5 ] ]
"=> error: type signature of #value changed"
r value.                                  "=> 3"
"Defining a class over an ObjC class is refused."
NSObject subclass: NSDate [ foo [ ^ 1 ] ]
"=> error: already exists and was not defined in Smalltalk"

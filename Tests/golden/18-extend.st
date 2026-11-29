"Stage 3: extend adds methods to existing classes (DESIGN 3.4); lookup order of DESIGN 3.2."

NSString extend [
    gShout [ ^ self uppercaseString , '!' ]
    gTwice [ ^ self , self ]
    size [ ^ 99 ]
]
"=> NSString"
'hey' gShout.                              "=> 'HEY!'"
'ab' gTwice gShout.                        "=> 'ABAB!'"
#sym gShout.                               "=> error: does not understand #gShout"
"Reachable from ObjC as well."
('hey' performSelector: #gShout).          "=> 'HEY!'"
"Primitives come first: String>>size is a primitive, the extension does not replace it for Smalltalk sends."
'abc' size.                                "=> 3"

NSArray extend [ gSum [ ^ self inject: 0 into: [:a :b | a + b] ] ]
#(1 2 3) gSum.                             "=> 6"
{4. 5} gSum.                               "=> 9"
NSNumber extend [ gDouble [ ^ self * 2 ] ]
21 gDouble.                                "=> 42"
1.25 gDouble.                              "=> 2.5"
NSObject extend [ gIsThing [ ^ false ] ]
NSObject subclass: GThing [ gIsThing [ ^ true ] ]
NSDate date gIsThing.                      "=> false"
GThing new gIsThing.                       "=> true"
"Instance methods of NSObject are reachable from classes too (as in ObjC)."
NSDate gIsThing.                           "=> false"

"Class-side extension; inherited by subclasses."
NSString class extend [ gGreeting [ ^ 'hello from ' , self name ] ]
NSString gGreeting.                        "=> 'hello from NSString'"
NSMutableString gGreeting.                 "=> 'hello from NSMutableString'"

"Replacing an existing Objective-C method warns and works (also for ObjC callers)."
NSValueTransformer allowsReverseTransformation.     "=> true"
NSValueTransformer class extend [ allowsReverseTransformation [ ^ false ] ]
"=> handled: replaces an existing Objective-C method"
NSValueTransformer allowsReverseTransformation.     "=> false"
sys methodTypes: #allowsReverseTransformation for: NSValueTransformer.    "=>~ B"
sys objcSend: #allowsReverseTransformation to: NSValueTransformer withArguments: #().    "=> false"

"Extensions of a Smalltalk-defined class see its instance variables and survive a redefinition."
NSObject subclass: GBox [ | v | v: x [ v := x ] ]
GBox extend [ doubled [ ^ v * 2 ] ]
(GBox new v: 21) doubled.                  "=> 42"
NSObject subclass: GBox [ | v | v: x [ v := x ]  v [ ^ v ] ]
(GBox new v: 5) doubled.                   "=> 10"
GBox class extend [ with: x [ ^ self new v: x ] ]
(GBox with: 7) v.                          "=> 7"

"Errors in extension definitions."
NSString extend [ | slot | ]
"=> error: instance variables can only be declared in the class definition"
NoSuchClass extend [ foo [ ^ 1 ] ]
"=> error: no such class"

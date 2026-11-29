"Stage 3: mistakes in class definitions are reported at definition time, with line and column."

NSObject subclass: GBad1 [ dealloc [ ^ nil ] ]
"=> error: #dealloc cannot be overridden"
NSObject subclass: GBad2 [ retain [ ^ self ] ]
"=> error: #retain cannot be overridden"
NSObject subclass: GBad3 [ GBad3 class >> allocWithZone: z [ ^ nil ] ]
"=> error: #allocWithZone: cannot be overridden"
NSObject subclass: GBad4 [ ratio [ <types: 'd@:@'> ^ 1 ] ]
"=> error: has 1 argument(s) but the selector takes 0"
NSObject subclass: GBad5 [ ratio [ <types: 'd:@'> ^ 1 ] ]
"=> error: must start with <return type>@:"
NSObject subclass: GBad6 [ ratio [ <types: 'd@:'> ^ 1 ] ratio [ ^ 2 ] ]
"=> error: method #ratio is defined twice"
NSObject subclass: GBad7 [ <protocol: NoSuchProtocolAnywhere> ]
"=> error: unknown protocol 'NoSuchProtocolAnywhere'"
NSObject subclass: GBad8 [ | a a | ]
"=> error: duplicate instance variable 'a'"
NSObject subclass: GBad9 [ foo [ undeclared := 3 ] ]
"=> error: undeclared variable 'undeclared'"
NSObject subclass: GBad10 [ | a | GBad10 class >> foo [ ^ a ] ]
"=> error: class-side methods cannot use instance variable 'a'"
NSObject subclass: GBad11 [ unionArg: u [ <types: 'v@:(U=ic)'> ] ]
"=> error: unsupported type (union)"
sys evaluate: 'NSObject subclass: GBad12 [ <weird: x> ]'.
"=> error: unknown class pragma <weird:>"
"Nothing of a failed definition is created."
NSClassFromString value: 'GBad4'.          "=> nil"
"Syntax errors inside a class body report the line and column."
sys evaluate: 'NSObject subclass: GBad13 [
    foo [ ^ 1 + ]
]'.
"=> error: line 2, column 17: expected expression"
sys evaluate: 'NSObject subclass: GBad14 [ foo [ ^ 1 ]'.
"=> error: expected ']' to close the definition of GBad14"
sys evaluate: 'NSObject subclass: GBad15 [ 3 + 4 ]'.
"=> error: expected a method"
GBad10 new foo.                            "=> error: undefined global 'GBad10'"

"super outside a method."
super foo.                                 "=> error: super can only be used inside a method"

"Exception classes can be subclassed in Smalltalk."
Error subclass: GAppError [ | code | code [ ^ code ] code: c [ code := c ] ]
[(GAppError new code: 42) signal: 'app failed'] on: GAppError do: [:e | e code].   "=> 42"
[(GAppError new code: 1) signal: 'x'] on: Error do: [:e | e messageText].           "=> 'x'"
[GAppError new signal: 'boom'] on: ZeroDivide do: [:e | 0].                        "=> error: GAppError: boom"
"Interrupted is outside Error: on: Error do: does not catch it, on: Interrupted do: and on: Exception do: do."
[Interrupted new signal] on: Error do: [:e | #caught].                              "=> error: Interrupted"
[Interrupted new signal] on: Interrupted do: [:e | #caught].                        "=> #caught"
[Interrupted new signal] on: Exception do: [:e | e messageText].                    "=> 'evaluation interrupted'"
(Interrupted inheritsFrom: Error).                                                  "=> error: does not understand"
(Interrupted superclass).                                                           "=> Exception"
(ZeroDivide superclass).                                                            "=> Error"

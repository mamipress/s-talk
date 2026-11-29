"Chapter 8: methods added to existing Cocoa classes with extend."

NSString extend [
    shout [ ^ self uppercaseString , '!' ]
]

NSNumber extend [
    double [ ^ self * 2 ]
]

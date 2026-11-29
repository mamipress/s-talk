"Draw demo: an NSView subclass written in Smalltalk.
 Click in the window to add dots."
(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'The draw demo needs AppKit: open Examples/18_DrawDemo in STalkApp']
    ifFalse: [
        | w style |
        style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
        w := NSWindow alloc initWithContentRect: (300@300 extent: 360@260)
            styleMask: style backing: NSBackingStoreBuffered defer: false.
        w setTitle: 'Draw Demo'.
        w setReleasedWhenClosed: false.
        w setContentView: (DrawView alloc initWithFrame: (0@0 extent: 360@260)).
        w makeKeyAndOrderFront: nil.
        Smalltalk at: #TheDrawWindow put: w].

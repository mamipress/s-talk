"Chapter 18 exercises: DrawDemo with other colours and lines between the dots.
 Open this directory as a project in STalkApp.
 Click to add dots; right-click to clear."

| w style |
style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
    | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
w := NSWindow alloc initWithContentRect: (300@300 extent: 360@260)
    styleMask: style backing: NSBackingStoreBuffered defer: false.
w setTitle: 'Draw Exercise'.
w setReleasedWhenClosed: false.
w setContentView: (DrawView alloc initWithFrame: (0@0 extent: 360@260)).
w makeKeyAndOrderFront: nil.
Smalltalk at: #TheDrawWindow put: w.

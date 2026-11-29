"Hello built in code: a window, a label and a button (chapter 3, sections 3.1-3.3).
 Open this directory as a project in STalkApp:
     .build/debug/STalkApp Examples/03_HelloWindow
 The same lines can be typed into the workspace one by one."

"3.1 A window with a title bar, close and minimize buttons and a resizable frame."
style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
    | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable.
w := NSWindow alloc initWithContentRect: (200@300 extent: 320@124)
    styleMask: style backing: NSBackingStoreBuffered defer: false.
w setTitle: 'Hello'.
w setReleasedWhenClosed: false.
w makeKeyAndOrderFront: nil.

"3.2 A label. The origin is the bottom-left corner of the window."
label := NSTextField labelWithString: 'Hello, world'.
label setFont: (NSFont systemFontOfSize: 24).
label setFrame: (20@72 extent: 280@32).
w contentView addSubview: label.

"3.3 A button whose block changes the greeting."
button := NSButton buttonWithTitle: 'あいさつを変える' target: nil action: nil.
button setFrame: (20@20 extent: 160@32).
w contentView addSubview: button.
button onAction: [:sender | label setStringValue: 'こんにちは、s-talk!'].

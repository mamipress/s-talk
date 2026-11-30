# s-talk

[日本語](README.md) | English

s-talk is a Smalltalk for macOS that talks to the Objective-C runtime directly (a modern take on F-Script). It is written in Swift.
Every value is an ObjC object, and a message reaches a Smalltalk method or a Cocoa method with the same syntax.
It comes with a workspace, an inspector, a class browser and a debugger, live replacement of classes written in files
(they become real ObjC classes), and a Visual Basic-style UI builder.

```smalltalk
w := NSWindow alloc initWithContentRect: (200@300 extent: 320@120)
    styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
    backing: NSBackingStoreBuffered defer: false.
w setTitle: 'Hello from s-talk'; makeKeyAndOrderFront: nil.
(1 to: 10) inject: 0 into: [:a :b | a + b].
```

## Requirements

- macOS 14 or later (developed and checked on arm64: macOS 27.2.1 / Xcode 27.2 / Swift 6.4.2)
- Xcode or the Command Line Tools (a Swift 5.10 or later toolchain; libffi comes from the SDK)
- The first build fetches SwiftUIX (https://github.com/SwiftUIX/SwiftUIX), so it needs a network connection

## Build and run

```sh
swift build
swift run STalkApp                      # the IDE (workspace)
swift run STalkApp Examples/14_CounterUI   # open a project (main.st shows the UI)
swift run stalk                         # the command-line REPL
swift run stalk -e '3 + 4'              # evaluate an expression
swift run stalk Tests/golden/15-classes.st   # run a file (use STalkApp for examples that need AppKit)
swift run stalk pkg add https://github.com/mamipress/stalk-datekit   # bring a package into Packages/ (also install / update / remove / list / check)
swift run stalk-test                    # unit and golden tests
swift run STalkApp --selftest all       # GUI self-tests (windows open, PNGs go to .bridge/shots/, then it quits)
Packaging/make-ide-app.sh               # build the IDE as a double-clickable app (dist/s-talk.app)
Packaging/make-app.sh Examples/20_Memo --name Memo   # turn an s-talk project into a standalone app (dist/Memo.app)
open Packaging/Xcode/STalk.xcodeproj    # the same with Xcode (settings are in Packaging/Xcode/App.xcconfig)
```

Packages (classes and extensions written by others) are listed in `stalk.json` as a Git URL with a version range, a ZIP
archive or a folder, and `stalk pkg` (or File ▸ Packages… in the IDE) brings them into the project's `Packages/` folder. Top-level statements of packages are not
run (`docs/LANGUAGE.en.md` section 6; example: `Examples/27_Packages`).

The apps are ad-hoc signed, so they run on the Mac that built them. Giving them to other people needs Developer ID
signing and notarization. The scripts have the steps for that, but they have not been run and checked yet.

## Five-minute tour

1. **Workspace**: `swift run STalkApp`. Put the caret on a line and press ⌘P (Print it), ⌘D (Do it) or ⌘I (Inspect it).
   Variables need no declaration. `NSDate date`, `NSWorkspace sharedWorkspace runningApplications` and the like just work.
2. **Inspector**: open anything with ⌘I and walk through its properties, slots and elements.
   The pane at the bottom evaluates expressions with `self` bound to the object.
3. **Class files**: open `Examples/12_Counter` with File ▸ Open Project… (⇧⌘O), change a method in `Counter.st` and Accept (⌘S).
   The objects in the open window use the new behaviour from the next call.
4. **UI builder**: open `Examples/14_CounterUI` as a project and select `Counter.stui` in the sidebar. Add components by
   double-clicking (or dragging) them from the palette, drag to move, resize with the handles, and change titles and colours
   in the inspector on the right. ⌘Z undoes, ⌘S saves.
5. **Handlers**: double-click a button on the canvas. A method stub is added to the owner class (`CounterController.st`)
   and selected in the editor. Write the body, Accept, then press ⌘R (test mode) to open the real window and click the button.
6. **Debugger**: Do it on `nil foo` in the workspace and the debugger opens (it stops before unwinding). Look at the frames
   and variables, and evaluate expressions in the context of a frame in the pane at the bottom. Fix the method, Accept,
   and Restart to run that frame again. You can also stop with `self halt` and step with Into / Over / Out.
   Smalltalk ▸ Debug on Error turns it on and off.

A new UI starts with File ▸ New UI… (⇧⌘N). From Smalltalk: `sys editUI: 'Panel.stui'` (builder) /
`sys loadUI: 'Panel.stui' owner: obj` (run).

## Embedding in an existing Swift app

```swift
import STalkKit

STalk.shared.installMenu()                       // the "s-talk" menu (workspace, browser, Transcript)
STalk.shared.setGlobal("model", value: myModel)  // Smalltalk code can refer to it as model
STalk.shared.showWorkspace()
let v = try STalk.shared.evaluate("model name size")
```

To use only `.stui` UIs, link STalkUI and call `STUIRuntime.install(STalk.shared.interpreter)` (then `sys loadUI:owner:` works),
or call `STUILoader.load(path:owner:interpreter:)` from Swift. For the SwiftUIX components as well, link STalkSwiftUIX and call
`STalkSwiftUIX.register()`. To include the builder, link STalkBuilder and call `STalkBuilder.install()`.
The smallest example is `Examples/23_EmbedDemo`.

## Documentation

- `docs/LANGUAGE.en.md` — language reference (syntax, the ObjC bridge, class definitions, `sys`)
- `Examples/` — examples (12_Counter, 14_CounterUI, 20_Memo, 24_Contacts, 26_MarkdownReader and others).
  The number at the start of a folder name is the chapter number in the book "Introduction to s-talk"
- `Tests/README.md` — the format of the golden tests
- `Packaging/Xcode/README.en.md` — building apps with the Xcode project

The book "Introduction to s-talk" is not part of this repository.

## License

s-talk is released under the MIT License (`LICENSE`).

Some components of the UI builder use SwiftUIX (Copyright (c) Vatsal Manot, MIT License).
Distributing something that includes SwiftUIX requires shipping the text of its MIT license with it. Apps made with the scripts
in `Packaging/` (the IDE, and apps made from projects) get it automatically as `Contents/Resources/Licenses/SwiftUIX-LICENSE.txt`.
Only the STalkSwiftUIX target depends on SwiftUIX; the other targets can be used without it.

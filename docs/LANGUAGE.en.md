# s-talk Language Reference

[日本語](LANGUAGE.md) | English

s-talk is a Smalltalk that uses the Objective-C runtime of macOS directly. Every value is an ObjC object, and a message
reaches a primitive, a method defined in Smalltalk, or an ObjC method with the same syntax.

## 1. Expressions

```smalltalk
42  16r1F  -7  3.14  1e10          "integers (64-bit; floating point on overflow) and floats. Both are NSNumber"
'it''s'  $a  #foo  #at:put:  #+    "string (NSString), character (a string of length 1), symbols"
#(1 $a 'x' #foo (2 3))  {1. 2 + 3}  #{#a -> 1. 'b' -> 2}    "literal array / dynamic array / dictionary"
3 @ 4    0@0 extent: 10@20    0@0 corner: 5@5               "point (NSPoint), rectangle (NSRect)"
nil  true  false  self  super  thisContext
x := 3 + 4 * 2.                     "assignment. Binary messages go left to right (no arithmetic precedence) → 14"
Transcript show: 'a'; cr; show: 'b'.    "cascade"
[:x :y | | t | t := x + y. t * 2] value: 1 value: 2.     "block"
| a b |                              "temporary declaration at the top (not needed in the workspace)"
```

Message precedence: unary > binary > keyword. Statements are separated by `.`, comments are `"…"`.

## 2. Differences from Smalltalk-80

- **Indexes start at 0** (`#(10 20) at: 0` → 10).
- **A message to nil is an error** (except a few such as `isNil` `notNil` `ifNil:` `printString` `==` `=` `class`).
  `nil class` is `UndefinedObject`.
- Exceptions only unwind: `on:do:` `ensure:` `ifCurtailed:` `signal` `signal:` `return:` `retry` `pass`. There is no `resume:`.
  `ensure:` blocks run before the handler. Exception sets: `ZeroDivide, KeyNotFound`.
- Hierarchy: `Exception` ─ `Error` ─ (`ZeroDivide` `MessageNotUnderstood` `SyntaxError` (─ `NameCollision`) `ObjCException` `CocoaError` `TypeMismatch`
  `IndexOutOfBounds` `KeyNotFound` `BlockCannotReturn`), `Exception` ─ `Interrupted` (⌘.; not caught by `on: Error do:`).
  `Error subclass: MyError [ ]` defines your own exception.
- The debugger (section 8) stops **before unwinding** on an error that no `on:do:` catches. From the stopped frame you can
  restart it or return a value, but **a restart does not undo side effects** (assignments and sends made so far stay).
  There is no `resume:` (continuing from the point of the error). `halt` / `halt: 'reason'` can be sent to any object;
  it stops if a debugger is attached and does nothing otherwise. An evaluation terminated in the debugger leaves in a way
  that is not an exception (neither `on: Error do:` nor `on: Exception do:` catches it, and the tools report nothing;
  `ensure:` runs). An error raised inside an `ensure:` / `ifCurtailed:` block while a Restart / Return / Terminate of the
  debugger is unwinding does not stop in the debugger; it becomes a one-line warning and the unwinding continues.
- No `become:`, no arbitrary-precision integers, no image (the `.st` files are the source of truth).
- `true` / `false` are NSNumber booleans. Symbols compare by identity (`#a = 'a'` is false).
- A nil put into a collection is stored as NSNull and comes back as nil.
- An undeclared lowercase variable is a workspace variable (no declaration needed). Lowercase globals that the host set
  with `setGlobal`, and C functions, can also be referred to by name.

## 3. How a message is resolved

1. Primitives for the kind of receiver (number, string, array, dictionary, block, class…): `+` `at:` `do:` `collect:` `ifTrue:` …
   Control structures given block literals (`ifTrue:` `whileTrue:` `to:do:` `and:` …) are inlined.
2. Methods defined in Smalltalk (class definitions and `extend`), looked up along the class hierarchy.
3. Primitives for any object (`printString` `=` `==` `->` `isNil` `perform:` `respondsTo:` …).
4. The ObjC runtime (through libffi; common signatures take a typed fast path).
5. Otherwise `MessageNotUnderstood` (with suggestions of similar selectors).

Primitives do not intercept Cocoa names (`objectAtIndex:` `count` and so on), so those go to the ObjC methods as they are.

## 4. The ObjC bridge

- A keyword message is an ObjC selector: `dict setObject: 1 forKey: 'k'` → `setObject:forKey:`.
- Arguments and return values are converted according to the type encoding:

| Type | On the Smalltalk side |
|---|---|
| `@` `#` | object / class (nil allowed) |
| `B` `c` | boolean (an integer is also accepted as an argument) |
| `c C s S i I l L q Q` | integer (out of range is an error) |
| `f d` | number |
| `:` | symbol (or string) |
| `*` | string |
| `{…}` | NSValue (readable with `x` `y` `width` `origin` and so on), or an array of numbers `{0. 0. 10. 20}` |
| `^T` | `STRef new` (out parameter; read it with `value`), `STPointer`, NSData |
| `@?` | block (the signature comes from the API metadata; for an API without it, `aBlock asBlock: 'v@?@'`) |
| `v` | nil |

- Ownership is automatic (alloc/new/copy/mutableCopy are +1; init consumes the receiver). An ObjC exception becomes
  `ObjCException`; passing nil for a trailing `error:` turns the NSError into a `CocoaError`.
- Variadic: `NSString stringWithFormat: '%d-%@' with: 3 with: 'x'`. C functions: `NSMakeRect value: 0 value: 0 value: 10 value: 20`.
- A `^` or an error inside a callback from an API that was given a block is raised again from that API call (a pending unwind).

### SDK constants, enums, C functions and block types (API metadata)

A table extracted from the macOS SDK headers ships with the system. It covers Foundation, AppKit, CoreGraphics, QuartzCore,
CoreFoundation, CoreText, WebKit, CoreData, CoreImage, ImageIO, UniformTypeIdentifiers, UserNotifications, CoreLocation,
MapKit, PDFKit, AVFoundation (including AVFAudio and CoreMedia), AVKit, and `math.h` `stdlib.h` `string.h` of libc, libdispatch
and the ObjC runtime. For block types only, it also covers about 30 more frameworks (Photos, Vision, CloudKit, StoreKit,
SpriteKit and others).

- **Enum values and numeric constants can be written by name.** They are ordinary global names whose values are numbers:

  ```smalltalk
  NSUTF8StringEncoding.                                    "→ 4"
  NSWindowStyleMaskTitled | NSWindowStyleMaskClosable.      "→ 3"
  (anArray indexOfObject: x) = NSNotFound
  NSWindow alloc initWithContentRect: (0@0 extent: 400@300)
      styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
      backing: NSBackingStoreBuffered defer: false
  ```

  Combine flags with the binary operator `|` and test them with `&` (the same as `bitOr:` `bitAnd:`; integers only.
  `|` and `&` on booleans work as before). Binary operators bind tighter than keyword messages, so the example above needs
  no parentheses. Macros whose value is a constant, such as `M_PI`, `NSIntegerMax`, `NSTimeIntervalSince1970` and
  `DISPATCH_TIME_NOW`, work the same way. Unsigned values that do not fit in `Int64` (`NSUIntegerMax`, `NSEventMaskAny`)
  become Floats (they can still be passed as arguments). There is no `YES` / `NO` (use `true` / `false`).
- **Exported constants** (`NSFontAttributeName`, `NSRunLoopCommonModes`, `NSWindowWillCloseNotification`, `NSZeroRect`,
  `kCFBooleanTrue` …) can also be written by name. Their values are taken from the loaded framework. If the framework is not
  loaded, the error is
  `constant 'NSFontAttributeName' belongs to AppKit, which is not loaded (try sys import: 'AppKit')`
  (the `stalk` CLI does not load AppKit; numeric enums work without loading anything).
  Constants of CoreFoundation reference types (`kCTFontAttributeName` and the like) come as objects and can be dictionary keys.
- **Name precedence**: temporaries and instance variables → workspace variables (ones that have been assigned) →
  globals of `Smalltalk at:put:` → classes → constants of the API metadata → C functions. A name you defined always wins.
- **C functions can be called without a declaration**: `cbrt value: 27`, `hypot value: 3 value: 4`, `CGRectGetMaxX value: r`,
  `CFStringGetLength value: 'hello'` (an object can be passed for an argument of a CoreFoundation reference type).
  To choose the types yourself, use `sys cFunction: 'cbrt' types: 'dd'` as before (it takes precedence). Functions of
  libraries outside the table (`getuid` and the like) still need a declaration. These cannot be called:
  - Functions defined inline in the headers (`NSSwapShort`, `CGVectorMake`, `NSEventMaskFromType` and others; the error says
    `… declares it inline in its headers`). The 20 that the shim wraps, such as `NSMakeRect` `NSMakeRange` `NSMaxRange`
    `CGRectMake` `dispatch_get_main_queue`, can be called.
  - Function-like macros (`NSLocalizedString`, `CFSTR`, `MIN` and others; they are not in the table, so the name is undefined).
  - Variadic functions take only their fixed arguments (extra arguments can be passed only to `NSLog` and `printf`).
- **Block types**: if the table has the type of a block parameter of a method or function, it is used. No `asBlock:` is needed:

  ```smalltalk
  re enumerateMatchesInString: 'a1b22' options: 0 range: {0. 5}
      usingBlock: [:match :flags :stop | r add: match range].
  NSTimer scheduledTimerWithTimeInterval: 1 repeats: true block: [:timer | …].
  dispatch_sync value: queue value: [ … ]
  ```

  When the same selector has different types in different classes (`enumerateObjectsUsingBlock:` differs between NSArray
  and NSSet), the class of the receiver decides.
  **Passing a block with parameters to an API that is not in the table is an error**
  (`the block type of this parameter is not known …`). Earlier versions treated every parameter as an object and could crash
  on a parameter such as `BOOL *`. In that case, state the type: `[:token | …] asBlock: 'v@?i'`.
  A block without parameters `[ … ]` can be passed as it is even when the type is unknown.
- To look things up: `sys apiNames: 'NSWindowStyleMask'` (an array of the names of constants, enums and functions that start
  with the prefix; at most 1000), `sys apiInfo: 'NSUTF8StringEncoding'`
  (→ `'NSUTF8StringEncoding = 4 (enum, Foundation)'`; the types for a function; for a selector that takes a block,
  `sys apiInfo: 'sortedArrayUsingComparator:'` gives the block type; nil if it is not in the table).

### Type encoding cheat sheet

| Notation | Meaning | | Notation | Meaning |
|---|---|---|---|---|
| `v` | void | | `@` | id |
| `B` | BOOL (arm64) | | `#` | Class |
| `q` / `Q` | NSInteger / NSUInteger | | `:` | SEL |
| `i` / `I` | int / unsigned | | `d` / `f` | double / float |
| `{CGPoint=dd}` | NSPoint | | `{CGSize=dd}` | NSSize |
| `{CGRect={CGPoint=dd}{CGSize=dd}}` | NSRect | | `{_NSRange=QQ}` | NSRange |
| `^v` | void * | | `^@` | id * |

The type of a method is `<return>@:<arguments…>` (for example `'d@:q'` is `- (double)foo:(NSInteger)n`).

## 5. Class definitions (the same in files and in the workspace)

```smalltalk
NSObject subclass: Counter [
    "class comment"
    | count step |                     "instance variables (slots)"
    <protocol: NSCopying>              "adopted protocol"
    Instances := 0.                    "class variable (initialized only the first time)"

    Counter class >> new [ Instances := Instances + 1. ^ super new ]
    init [ super init. count := 0. step := 1. ^ self ]
    increment [ count := count + step ]          "returns self when there is no ^"
    count [ ^ count ]
    + other [ ^ count + other count ]            "binary method"
    ratio [ <types: 'd@:'> ^ count / 10 ]         "states the types used when ObjC calls it"
    copyWithZone: zone [ ^ Counter new ]          "the types come from NSCopying"
    description [ ^ 'Counter(' , count printString , ')' ]    "used by ObjC's %@ and by printString"
]

Counter subclass: Fast [ init [ super init. step := 10. ^ self ] ]
NSString extend [ shout [ ^ self uppercaseString , '!' ] ]
NSString class extend [ hello [ ^ 'hello' ] ]
```

- What you get is a real ObjC class. Its methods can be called from ObjC too (`performSelector:`, KVC, delegates,
  target/action, `isEqual:`/`hash` for `NSSet`, `compare:` for `sortedArrayUsingSelector:` (needs `<types: 'q@:@'>`), and so on).
- Method types: `<types:>` → the method of the same name in the superclass → the protocols of `<protocol:>` →
  the protocols the superclass adopts → the default (everything is id). `drawRect:` `mouseDown:` `numberOfRowsInTableView:`
  and the like get the right types automatically.
- Instance variables can be read and written through KVC (`obj valueForKey: 'count'`), and a `setCount:` setter is added
  automatically (for nib outlets; a method of the same name that you write takes precedence). Assigning to a slot of an
  observed object notifies KVO.
- Evaluating the same definition again redefines the class: existing instances use the new methods at once. Instance
  variables can be added and removed. Changing the superclass or the types of a method needs a restart.
- Selectors that cannot be defined: `retain` `release` `autorelease` `dealloc` `retainCount` `allocWithZone:`
  `respondsToSelector:` `valueForUndefinedKey:` `setValue:forUndefinedKey:` and some others.
- Inside a method, you cannot assign to an undeclared lowercase variable (declare it as a temporary, an instance variable
  or a class variable).

## 6. Files and projects

- `sys fileIn: 'Counter.st'` / `stalk Counter.st`: evaluates definitions and statements from top to bottom.
- `sys fileInDirectory: 'MyApp'` / `stalk MyApp` / File ▸ Open Project… in STalkApp / `STalkApp MyApp`:
  reads the packages in `Packages/` first (see "Packages" below), then `*.st` recursively, superclasses first, and runs
  `main.st` last.
- A project watches its files and reloads the ones that change. **A reload applies only class definitions and extends;
  it does not run top-level statements again.** If it fails, the previous definitions stay.
- **Name collisions**: when two files of one project (of one folder, for `sys fileInDirectory:`) define a class with the same
  name, or the same method on the same side of the same class (`extend` and `extend`, or `extend` and a class body), it is an
  error (`NameCollision`).
  - On loading: neither file is loaded (unrelated files are). The error shows both places:
    `Helper is defined in both LibA/A.st:1 and LibB/B.st:1`, `NSString>>shout is defined in both …`, `NSString class>>hello …`.
    `stalk MyApp` exits non-zero.
  - On a reload, an Accept, or `sys fileIn:` of a file inside the project: nothing is applied; the previous definitions stay.
  - To move a class to another file, first remove it from the old file and save that, then save the new one (the other
    order is an error).
  - Overlaps inside one file, redefinitions in the workspace, and redefinitions from another project or from a file outside
    the project still work as before: the later one wins.
- The project window of the IDE: an outline (files / classes / methods; packages in a "Packages" section below: package → file →
  class → method), Accept (⌘S: save and apply), an error pane, New Class…. Both places of a name collision error (`A.st:1` and
  `B.st:2`) open with a click.
- A subfolder with its own `stalk.json` (for example the source of a package kept next to the project) is not read as part of
  the project.

### Packages

Packages bring classes and extensions written by others into the project's `Packages/` folder. There is no central registry:
a package is named by a Git URL and a tag, a ZIP archive, or a local folder.

```
MyApp/
    stalk.json        the dependencies (written by hand or by stalk pkg add)
    stalk.lock        what was installed (written by stalk pkg; commit it)
    main.st
    Packages/         the installed packages (committing them is recommended)
        DateKit/
            stalk.json
            DateKit.st
```

**`stalk.json`** (the same format for applications and packages; JSON with sorted keys; a file written by s-talk is
byte-identical after reading and writing it again):

```json
{
  "dependencies": {
    "DateKit": { "git": "https://github.com/someone/stalk-datekit", "version": "^1.2.0" },
    "Pinned": { "git": "https://github.com/someone/pinned", "rev": "main" },
    "Zipped": { "zip": "https://example.com/zipped-1.0.zip" },
    "Local": { "path": "../shared/Local" }
  },
  "description": "…", "license": "MIT", "name": "Contacts", "prefix": ["CT"], "stalk": ">=0.5", "version": "1.0.0"
}
```

| Key | Meaning |
|---|---|
| `name` | The package name (its folder name below `Packages/`). Starts with a letter or digit; letters, digits, `-` and `_`. Must match the name it is required by |
| `version` | `major.minor.patch`. Corresponds to the Git tag `v1.2.0` or `1.2.0` |
| `dependencies` | name → source: `git` + `version` (a range), `git` + `rev` (pinned to a commit, tag or branch), `zip` (a URL or a local file), or `path` (a local folder) |
| `stalk` | The s-talk versions it needs (the current version is `0.5.0`) |
| `description` `license` `prefix` | Description, licence, class-name prefix (recorded only, for now) |

- Version ranges: `^1.2.0` (from 1.2.0 up to, not including, 2.0.0; `^0.3.1` means 0.3.x and `^0.0.3` only 0.0.3), `~1.2.0`
  (1.2.x), `>=1.0`, `1.2.3` (exactly that version).
- One version per package name (classes are real ObjC classes, so a process has one class of a name). Requirements that cannot
  be met together are an error when fetching, listing who requires which range. The resolver does not backtrack to look for
  another combination.
- A relative `path` and a local `zip` count from the project folder in the application's `stalk.json`, and from the package's
  original folder inside a package that came from a `path`. Packages from Git or ZIP cannot have relative dependencies.

**Commands** (run in the project folder, or pass `--project DIR`):

| Command | What it does |
|---|---|
| `stalk pkg add <Git URL / ZIP URL or file / folder> [--version RANGE \| --rev REV] [--name NAME]` | Adds it to `stalk.json` and fetches it. Without a range, a Git package gets `^x.y.z` of its newest tag |
| `stalk pkg install` | Makes `Packages/` match `stalk.json` and `stalk.lock` (locked versions; only missing packages are fetched) |
| `stalk pkg update [NAME…]` | Moves packages (all, or the named ones) to the newest versions their ranges allow and rewrites the lock |
| `stalk pkg remove NAME` | Removes it; an error while another package depends on it |
| `stalk pkg list` | The installed packages and their state (`ok`, `modified locally`, `missing`, `not in stalk.lock`, `not required`, `not installed`) |
| `stalk pkg check` | Without fetching: checks `stalk.lock` against `Packages/`, name collisions, and packages that replace ObjC methods. Exits non-zero on problems |

- `--dry-run` shows the plan (packages added, updated, removed; new classes; extensions of existing classes such as Cocoa
  classes; collisions; replacements) and changes nothing.
- Before anything is written, the whole would-be project is checked for name collisions, and for package methods that would
  replace a method an ObjC class already has (rule 7 below; the same test as loading). Either is listed under its own heading
  (`Name collisions (nothing was changed):`, `Packages may not replace methods of Objective-C classes (nothing was changed):`),
  and `Packages/`, `stalk.json` and `stalk.lock` are left untouched (non-zero exit). Writing builds everything in a temporary folder next to the
  project and then swaps it in.
- A package changed by hand (its files differ from the sha256 in `stalk.lock`) and a folder the lock does not know stop the
  command before they would be replaced. `--force` replaces them.
- Git packages need the `git` command (without it, the message points to the Command Line Tools). `zip` and `path` work without
  `git`. Downloads are kept in `~/Library/Caches/s-talk/packages/` (`STALK_PACKAGE_CACHE` changes it).
- A package may contain `.st`, `.stui` and resource files only. A package with Swift files or symbolic links is refused. Files
  starting with a dot and a `Packages/` folder at the top of a package are not copied. ZIP archives with entries that point
  outside the destination (`..`, absolute paths) or with symbolic links are refused. An archive that holds a single folder (the
  GitHub layout) has the package inside that folder.
- **Nothing from a package runs automatically, neither when it is fetched nor when it is loaded** (there are no install
  scripts). The classes and extensions of a loaded package run with the same rights as the application.

**Loading rules** (`stalk MyApp`, `sys fileInDirectory:`, opening it in the IDE, distributed apps; the same without `stalk pkg`):

1. Each folder below `Packages/` is one package (without a `stalk.json`: a package without dependencies). Files directly in
   `Packages/` belong to no package and are not read.
2. Packages are read in dependency order (by the names in `dependencies` of their `stalk.json`), dependencies first. Inside a
   package the usual order applies (superclasses first). A `main.st` inside a package is not special.
3. **Package files apply definitions only (class definitions and `extend`); their top-level statements are not run.** If there
   are some, the Transcript says `Base.st in package DateKit: 1 top-level statement not run`. A package that needs
   initialisation provides a class method for its users to call (`DKCalendar setUp`, for example).
4. Then the application's files are read as before (`main.st` last).
5. A package listed in `stalk.lock` (without a lock: in the `dependencies` of the application's `stalk.json`) whose folder is
   missing from `Packages/` (`package Greeting is not installed (it is listed in stalk.lock); run \`stalk pkg install\``: one error
   naming all of them; packages that depend on them are not loaded either, and the same sentence says `so X is not loaded either`),
   a dependency of a package missing from `Packages/` (`… depends on X, which is not in Packages/; run \`stalk pkg install\``), a
   dependency cycle and an unreadable `stalk.json` below `Packages/` are errors. `sys fileInDirectory:` and `stalk MyApp` stop before running anything; the IDE
   shows them in the error pane and loads the unrelated packages and the application.
6. Name collisions are checked across all files of the packages and the application together.
7. A package extension that would replace a method an ObjC class already has is an **error** (a warning in the application).
   Nothing of that file is applied. The class side (`NSString class extend [ string [ … ] ]`) too. Extensions of classes defined in
   s-talk (by another package or the application) are not affected. `stalk pkg` and the IDE's confirmation sheet find this with
   the same test before anything is installed, and stop.

- A package finds its own folder (for `.stui` files and resources) with a class variable set to
  `sys currentFile stringByDeletingLastPathComponent` (part of the class definition, so it does run for packages), or with
  `sys packageDirectory: 'DateKit'`.
- Distributed apps (`Packaging/make-app.sh`, the Xcode App target, File ▸ Export as Application…) bundle `Packages/` even when
  `.gitignore` lists it. When there is a `stalk.lock` and `Packages/` does not match it (missing or changed packages), no app is
  made.

**The IDE's Packages window** (File ▸ Packages…, for the front project; also a double-click on the Packages section of the outline):

- A table of Name / Version / Source / Status. States: `ok`, `update available (x.y.z)`, `modified locally` (the files differ from the
  sha256 in `stalk.lock`), `missing`, `not in stalk.lock`, `not required`, `collision`. Below it, the selected package's description,
  license, source, classes, extensions (with the number of methods per class) and dependencies (Depends on / Required by).
- Buttons: Add… / Remove / Check for Updates / Update / Update All / Install (the same as `stalk pkg` add / remove / update / install).
  Install is enabled only when `stalk.json`, `stalk.lock` and `Packages/` disagree. Check for Updates lists the versions of Git
  packages (network); opening the window does not check.
- Fetching shows its progress and a Cancel button. Before anything is written, a sheet (Confirm Package Changes) shows the packages
  added, updated and removed with their versions, new classes, extensions of existing (Cocoa) classes and name collisions (both places;
  a click opens them) and replaced methods of Cocoa classes (the place; a click opens it). With a collision or a replacement, Apply
  is disabled.
- After Apply, added and updated packages are loaded at once (definitions only, with the same collision check as a reload). Removed
  packages, and classes or methods an update dropped, stay in the running program until s-talk quits (classes cannot be unloaded);
  the project window says so.
- A package file opened in the editor shows a banner `Greeting 1.0.0 — a package file. Changes are lost when the package is updated.`
  Accept asks first (Change Anyway / Cancel); after the change, the package is `modified locally`.

## 7. `sys` and the built-in objects

| Message | What it does |
|---|---|
| `sys fileIn: path` / `sys fileInDirectory: dir` | Reads a file / a directory |
| `sys loadNib: path owner: obj` | Loads a nib (or xib) and returns the array of top-level objects (IDE / STalkKit) |
| `sys loadUI: path owner: obj` | Loads a `.stui`, makes the window, connects it to the owner and returns the UI (`ui window` / `ui at: 'id'` / `ui show` / `ui warnings`) (STalkUI) |
| `sys loadUI: path` | Loads without an owner (nothing is connected) |
| `sys editUI: path` | Opens it in the UI builder (a new document if it does not exist; IDE / STalkBuilder) |
| `sys import: 'WebKit'` | Loads a framework |
| `sys cFunction: name types: enc` | Declares a C function (not needed for functions in the API metadata; section 4) |
| `sys cFunction: name` | Returns a C function by name: declared, in the built-in table, or in the API metadata |
| `sys apiNames: 'NSWindowStyleMask'` | Names of SDK constants, enums and C functions that start with the prefix (an array, at most 1000) |
| `sys apiInfo: 'NSUTF8StringEncoding'` | A description string for a name (or a selector that takes a block): value, types, framework. nil if unknown |
| `sys evaluate: string` | Compiles and evaluates a string |
| `obj halt` / `obj halt: 'reason'` / `sys halt` | Stops there if a debugger is attached (whatever the Debug on Error setting is). Otherwise does nothing. Returns the receiver |
| `sys debugOnError` / `sys debugOnError: true` | Whether an uncaught error opens the debugger. Sending `true` attaches a debugger if there is none (the IDE and host apps; in a distributed app only in developer mode) |
| `sys inspect: obj` / `sys browse: cls` / `sys showWorkspace` | Tools (IDE) |
| `sys objcSend: #sel to: obj withArguments: {…}` | Sends through the ObjC runtime (bypassing the Smalltalk tables) |
| `sys methodTypes: #sel for: obj` | The type encoding |
| `sys millisecondsToRun: [...]` / `sys runLoopFor: secs` | Timing / runs the run loop |
| `sys physFootprint` / `sys currentFile` / `sys version` | Memory / the file being loaded / the version (`s-talk 0.5.0`; the same version is compared with `stalk` in `stalk.json`) |
| `sys packageDirectory: 'DateKit'` | The path of `Packages/DateKit` of the loaded project; an error if there is none |
| `sys isBundledApp` | true inside an app made with `Packaging/make-app.sh` (false in the IDE and the CLI) |
| `sys resourcePath` | The project folder. In a distributed app, `Contents/Resources/Project` in the bundle (treat it as read-only). Otherwise the folder of the file being loaded, or the working directory |
| `sys applicationSupportDirectory` | Returns `~/Library/Application Support/<bundle ID>/` (creating it if needed). Without a bundle ID (the IDE started with `swift run`, the CLI) it uses the process name. The place for data an app keeps behind the scenes |
| `Transcript show: / showCr: / cr / tab` | Output |
| `Smalltalk at: #Name put: v` / `at:` | Globals |
| `button onAction: [:sender | ...]` | Attaches a block to an NSControl / NSMenuItem |

## 8. Using the IDE

Do it ⌘D / Print it ⌘P / Inspect it ⌘I (on the selection or the current line), Accept ⌘S (project editor), Interrupt ⌘.
(stops an endless loop during an evaluation), Class Browser ⇧⌘B (Smalltalk classes are marked ◆ and ObjC classes with
extensions +; it shows method sources and "Open in Editor"), Transcript ⇧⌘T.
The context menu (right click) of a code editor also starts with Do it / Print it / Inspect it / Quick Help.

Code editors (the workspace, the project editor and the evaluation pane of the inspector share these):

| Action | Keys | What it does |
|---|---|---|
| Complete | Esc or ⌃Space | At the start of an expression it lists variables, globals and class names; after a receiver it lists selectors. Choose with ↑ ↓, confirm with Return / Tab, close with Esc. Typing narrows the list |
| Placeholders | Tab / ⇧Tab | A keyword selector is inserted as `setObject: ‹object› forKey: ‹key›`. The first `‹…›` is selected, so just type, then Tab to the next |
| Quick Help | ⌃⌘? or ⌥-click | For the selector, class or variable at the caret: the type signature, the declaring class, the location and comment of a Smalltalk method, the superclass chain and so on. It has "Open in Class Browser" and "Search Apple Documentation" buttons |
| New line | Return | Keeps the indentation of the current line |

- Completion does not evaluate code. When the receiver is a class name, a workspace variable or global that holds a value,
  a literal, `Class new`, or `self` / `super` inside a class definition, only the messages of that class are listed (ObjC
  methods, methods defined in Smalltalk, and primitives such as `do:` `at:`). Otherwise selectors that start with the typed
  characters are listed from everything (the bottom edge of the list says which).
- Inside a class definition, instance variables, method and block parameters and temporaries are candidates too.
- When the caret is next to a parenthesis, bracket or quote, it and its partner are shown with a background colour.
- Closing a workspace or project window with unsaved edits asks first (Save or Accept / Cancel / Don't Save).

### Inspector

Open it with Inspect it (⌘I), `sys inspect: obj` or `obj inspect`. The table at the top (Name / Value / Class) can be
expanded with the triangles. The pane below evaluates expressions with `self` bound to the inspected object. At the very
bottom are an error line, the **Auto Refresh** checkbox and the **Refresh** button (⌘R).

- **The table follows the live object.** While Auto Refresh is on (the default), the visible rows (and their parents, and
  the `self` row at the top) are read again about every 0.5 seconds. Only rows whose value changed are rewritten; the
  selection, the scroll position and the expanded triangles stay. When the content of a row becomes a different object, or
  the number of elements of an array or dictionary changes, the rows under it are rebuilt (rows with the same name stay
  expanded). Nothing is read again while a cell is being edited or during an evaluation (except when stopped in the
  debugger). Unchecking the box stops it (the setting is saved); Refresh or ⌘R reads again on the spot.
- **Editing the Value column changes the original object.** Select a row and press Return, or double-click the Value, to
  get an input field. What you type is evaluated as a Smalltalk expression (`self` is the owner of the row; for example
  `NSDate date`, `42`, `'text'`, `nil`, `NSColor redColor`, `self minDate`). **Return confirms; Esc, or clicking elsewhere
  (the field losing focus), cancels.** On confirming, the value is checked against the type; if it fits it is written, and
  the value read back from the object is shown (so if the setter rounds or corrects the value, you see the result).
- Editable rows: properties with a setter (not `readonly`; written through the setter), slots of classes defined in
  Smalltalk, elements of mutable arrays, values of mutable dictionaries. Not editable: read-only properties, ObjC instance
  variables (memory is never written directly), rows of Swift properties (Mirror), group rows, the `self` row at the top,
  elements of immutable arrays, dictionaries and sets, and rows of objects whose class redefines `class` or `description`
  in Smalltalk. The tooltip of the Value says why.
- **Nothing is written when the type does not fit.** The value is compared with the declared type of the property: an
  object by class (a string does not go into an `NSDate` property; `nil` is allowed), a number must be a number (integer
  types also check the range; fractions do not fit), `BOOL` takes only `true` / `false`, a struct needs a value of the same
  shape (`0@0 extent: 10@20` and so on), `SEL` takes a symbol, `Class` takes a class. On a mismatch the setter is not called
  and the bottom line shows something like
  `Type mismatch: dateValue expects NSDate but got 'not a date' (NSString) — not changed`.
  Slots and elements of arrays and dictionaries take anything (`nil` goes into arrays and dictionaries as `NSNull`).
- Syntax errors, errors during the evaluation and exceptions thrown by the setter also appear in the bottom line, and the
  object does not change. This evaluation does not open the debugger.
- Double-clicking anywhere other than the Value (or on a row that is not editable) opens a new inspector on that value, as before.

### Debugger

When an error that no `on:do:` catches happens in an evaluation such as Do it, in a callback such as a button action or a
delegate method, or while a project loads, execution stops before unwinding and the debugger window opens. `halt` and ⌘.
(during an evaluation) stop too. While stopped, the other windows (workspace, editors, inspectors, the app you are making)
remain usable.

- Top: the command buttons. The keys in the table below are also in the Debug menu (enabled only while the debugger window
  is in front).
- Upper left: the frames (the chain of calls; the first is where it stopped). Selecting one changes the upper right (the
  source, with the current position in yellow) and the bottom.
- Lower left: the variables (self, arguments, temporaries, variables of outer blocks, instance variables). Editing a value
  evaluates the expression in the frame and assigns it. Double-click for an inspector.
- Lower right: the evaluation pane. It sees `self` and the variables of the selected frame (and can assign to them). Other
  lowercase names are workspace variables. `^` cannot be used.

| Command | Keys | What it does |
|---|---|---|
| Proceed | ⌘↩ | Stopped on an error: lets the error go on (it is reported as it would be without a debugger: the error pane and selection in the workspace, the Transcript for callbacks). Stopped by `halt`, ⌘. or a step: simply continues (even after ⌘. it does not become `Interrupted`; use Terminate to stop) |
| Restart | ⇧⌘R | Runs the selected frame again from the start. The method is looked up again, so a method you fixed and accepted while stopped is used. With ⌥ held (or Restart and Step ⌥⇧⌘R) it stops at the first statement |
| Return… | | Asks for an expression, makes its value the result of the selected frame, and continues in the caller |
| Terminate | | Ends the evaluation (`ensure:` runs; nothing is reported). Closing the window does the same |
| Into / Over / Out | ⇧⌘I / ⇧⌘J / ⇧⌘U | Step one statement at a time (when stopped by `halt`, ⌘. or a step; when stopped on an error, Restart first) |
| Open in Editor | | For a method frame, opens the method in the project editor. Fix, Accept, then Restart: that is "fix and continue" |

- If another error happens while stopped, a second window opens (nested). The older one cannot be used until the newer one
  is dealt with.
- Unchecking Smalltalk ▸ Debug on Error stops the debugger from opening on errors (`halt` still stops). The setting is saved.
  No debugger is attached when started with `--selftest` or with the environment variable `STALK_DEBUGGER=0`
  (`sys debugOnError: true` attaches one).
- During a modal session (an alert, a save panel), while a view is drawing (`drawRect:`) and in similar situations it does
  not stop; the error is handled as before and one line `(debugger not opened: reason)` goes to the Transcript.
- Proceeding after stopping with ⌘. continues the evaluation (there is no command that turns it into `Interrupted` as
  happens without a debugger; use Terminate to stop).
- While a debugger is attached, `on:do:` is slightly slower (about 8%) even when nothing is stopped. Without one there is
  no effect.

## 9. UI (.stui)

```smalltalk
"Counter.stui is a file made with the UI builder. Outlets connect to the owner's slots, actions to its methods"
NSObject subclass: CounterController [
    | countLabel count |
    incrementButtonClicked: sender [ count := (count ifNil: [0]) + 1. countLabel setStringValue: count printString ]
]
ui := sys loadUI: 'Counter.stui' owner: CounterController new.
ui show.
(ui at: 'countLabel') stringValue.
```

- A relative path is resolved against the directory of the file being loaded (`sys currentFile`), or the working directory.
- Problems while loading (an unknown component, a method the owner does not have, and so on) are warnings (`ui warnings`).
  A missing method raises MessageNotUnderstood when the control is clicked.
- Layout combines `frame` (absolute coordinates with a top-left origin) with either `anchors` (fixed to the edges of the
  parent) or `pins` (constraints: distances to the edges of the parent or of siblings, centring, minimum and maximum sizes).
  To just line things up, use a StackView.
- The owner of a TableView declares `<protocol: NSTableViewDataSource>` (this decides the method types). The handler editing
  and Sync Outlets of the builder add it if it is missing.

## 10. Examples

```smalltalk
"An NSView subclass (Examples/18_DrawDemo)"
NSView subclass: DrawView [
    | dots |
    initWithFrame: frame [ super initWithFrame: frame. dots := NSMutableArray new. ^ self ]
    drawRect: dirtyRect [
        NSColor systemTealColor setFill.
        NSBezierPath fillRect: self bounds.
        NSColor whiteColor setFill.
        dots do: [:p | (NSBezierPath bezierPathWithOvalInRect: ((p x - 6) @ (p y - 6) extent: 12 @ 12)) fill]
    ]
    mouseDown: event [
        dots add: (self convertPoint: event locationInWindow fromView: nil).
        self setNeedsDisplay: true
    ]
]

"A table data source (Examples/17_TableDemo)"
NSObject subclass: Rows [
    | rows |
    <protocol: NSTableViewDataSource>
    init [ super init. rows := {'a'. 'b'. 'c'}. ^ self ]
    numberOfRowsInTableView: tv [ ^ rows size ]
    tableView: tv objectValueForTableColumn: col row: i [ ^ rows at: i ]
]
```

For another example see `Examples/12_Counter` (a window, a label and a button made in code; the button's action is a
Smalltalk method).

"Chapter 27: an application that uses a package.
 stalk.json names the package Greeting (a folder in vendor/, the `path` source).
 `stalk pkg install` copied it to Packages/Greeting and wrote stalk.lock.
 Packages are loaded first (definitions only), then this project's files.
 Run it with `stalk Examples/27_Packages`."

| greeter |
greeter := GRGreeter language: 'ja'.
Transcript showCr: (greeter greet: 'Alice').
Transcript showCr: ((GRGreeter language: 'fr') greet: 'Bob').
Transcript showCr: 'packages' gr_shout.
Transcript showCr: GRGreeter languages printString.
Transcript showCr: (sys packageDirectory: 'Greeting') lastPathComponent.

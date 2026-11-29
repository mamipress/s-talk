"FirstProject: the smallest project. Run it with `stalk Examples/11_FirstProject`,
 or open this directory in STalkApp (File ▸ Open Project…).
 main.st is loaded last, after the class files."

Transcript showCr: 'main.st starts'.
Smalltalk at: #TheGreeter put: Greeter new.
Transcript showCr: (TheGreeter greet: 'world').
TheGreeter greeting: 'Good morning'.
Transcript showCr: (TheGreeter greet: 's-talk').

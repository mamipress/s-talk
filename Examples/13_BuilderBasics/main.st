"BuilderBasics: shows Hello.stui, the window built step by step in chapter 13.
 Open this directory as a project in STalkApp;
 select Hello.stui in the sidebar to edit it in the UI builder."

(NSClassFromString value: 'NSWindow') isNil
    ifTrue: [Transcript showCr:
        'This example needs AppKit: open Examples/13_BuilderBasics in STalkApp']
    ifFalse: [
        ui := sys loadUI: 'Hello.stui'.
        ui show.
        Transcript showCr: 'warnings: ' , ui warnings printString].

"Layout: anchors (Layout.stui) and stack views (Stacks.stui).
 Open this directory as a project in STalkApp and resize the two windows."

Smalltalk at: #TheStacks put: (sys loadUI: 'Stacks.stui').
TheStacks show.
Smalltalk at: #TheLayout put: (sys loadUI: 'Layout.stui').
TheLayout show.

"A view written in Smalltalk (DotView) placed by the UI builder
 (Draw.stui, a CustomView part).
 Open this directory as a project in STalkApp and click in the window."

Smalltalk at: #TheDrawUI put: (sys loadUI: 'Draw.stui' owner: DrawController new).
TheDrawUI show.

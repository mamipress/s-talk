"Control values: every control's value is read (Read) and written (Fill)
 by ControlsController.
 Open this directory as a project in STalkApp."

Smalltalk at: #TheControls
    put: (sys loadUI: 'Controls.stui' owner: ControlsController new).
TheControls show.

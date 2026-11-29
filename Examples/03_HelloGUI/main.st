"Hello made in the UI builder (Hello.stui).
 Open this directory as a project in STalkApp:
     .build/debug/STalkApp Examples/03_HelloGUI
 Select Hello.stui in the sidebar to edit the UI."

(sys loadUI: 'Hello.stui' owner: HelloController new) show.

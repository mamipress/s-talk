"Counter whose window was made in the UI builder (Counter.stui).
 Open this directory as a project in STalkApp;
 double-click Counter.stui in the sidebar to edit the UI."

(sys loadUI: 'Counter.stui' owner: CounterController new) show.

"Table made in the UI builder (Fruits.stui); FruitsController is its data source.
 Open this directory as a project in STalkApp."

Smalltalk at: #TheFruits
    put: (sys loadUI: 'Fruits.stui' owner: FruitsController new).
TheFruits show.

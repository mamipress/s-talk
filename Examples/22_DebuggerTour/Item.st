NSObject subclass: Item [
    "One line of an order: a name, a unit price and a quantity."
    | name price quantity |

    Item class >> name: aString price: aNumber quantity: anInteger [
        ^ self new setName: aString price: aNumber quantity: anInteger
    ]

    setName: aString price: aNumber quantity: anInteger [
        name := aString.
        price := aNumber.
        quantity := anInteger.
        ^ self
    ]

    name [ ^ name ]
    price [ ^ price ]
    quantity [ ^ quantity ]

    "The bug of the tour (chapter 22) is in this method."
    subtotal [
        ^ self price * self quantitiy
    ]
]

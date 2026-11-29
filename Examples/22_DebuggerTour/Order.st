NSObject subclass: Order [
    "An order: a list of items. The total is the sum of the items plus the shipping fee."
    | items |

    "Two items: 180 x 3 + 120 x 2 = 780."
    Order class >> sample [
        | order |
        order := self new.
        order add: (Item name: 'Notebook' price: 180 quantity: 3).
        order add: (Item name: 'Pen' price: 120 quantity: 2).
        ^ order
    ]

    init [
        super init.
        items := NSMutableArray new.
        ^ self
    ]

    add: anItem [
        items add: anItem.
        ^ anItem
    ]

    items [ ^ items ]

    subtotal [
        | sum |
        sum := 0.
        items do: [:each | sum := sum + each subtotal].
        ^ sum
    ]

    "Free from 1000, otherwise 300."
    shippingFor: amount [
        amount >= 1000 ifTrue: [^ 0].
        ^ 300
    ]

    total [
        | sum |
        sum := self subtotal.
        ^ sum + (self shippingFor: sum)
    ]
]

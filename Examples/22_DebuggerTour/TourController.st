NSObject subclass: TourController [
    "Debugger tour (chapter 22): a window with two buttons.
     Total     -> Order>>total, which fails in Item>>subtotal until the method is fixed.
     Shipping  -> stops at the halt below (when a debugger is attached), to step from there."
    | window label order clicks |

    init [
        super init.
        order := Order sample.
        clicks := 0.
        ^ self
    ]

    open [
        | total shipping style |
        style := NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable.
        window := NSWindow alloc initWithContentRect: (200@300 extent: 320@130)
            styleMask: style backing: NSBackingStoreBuffered defer: false.
        window setTitle: 'Debugger Tour'.
        window setReleasedWhenClosed: false.
        label := NSTextField labelWithString: 'Press Total'.
        label setFrame: (20@76 extent: 280@28).
        label setFont: (NSFont systemFontOfSize: 18).
        total := NSButton buttonWithTitle: 'Total' target: self action: #showTotal:.
        total setFrame: (20@24 extent: 110@32).
        shipping := NSButton buttonWithTitle: 'Shipping' target: self action: #showShipping:.
        shipping setFrame: (140@24 extent: 110@32).
        window contentView addSubview: label.
        window contentView addSubview: total.
        window contentView addSubview: shipping.
        window makeKeyAndOrderFront: nil.
        ^ self
    ]

    showTotal: sender [
        clicks := clicks + 1.
        label setStringValue: 'Total: ' , order total printString
            , '  (click ' , clicks printString , ')'
    ]

    showShipping: sender [
        | sum fee |
        self halt.
        sum := order subtotal.
        fee := order shippingFor: sum.
        label setStringValue: 'Shipping: ' , fee printString
    ]

    order [ ^ order ]
    label [ ^ label ]
    window [ ^ window ]
    clicks [ ^ clicks ]
]

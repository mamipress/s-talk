NSObject subclass: ControlsController [
    "Owner of Controls.stui: reads and writes the value of every kind of control."
    | greeting nameField secretField searchField combo notes datePicker
      checkbox radioSmall radioLarge toggle popup segments colorWell
      slider valueLabel progress stepper level report |

    "Sent on every keystroke (the 'changed' event)."
    nameChanged: sender [
        greeting setStringValue: 'Hello, ' , nameField stringValue
    ]

    "Sent when Return is pressed in the field (its action)."
    nameEntered: sender [
        self read: sender
    ]

    "The radio buttons share this action, which makes them one group."
    sizeChanged: sender [
        greeting setStringValue: 'Size: ' , sender title
    ]

    sliderChanged: sender [
        progress setDoubleValue: slider doubleValue.
        valueLabel setStringValue: slider integerValue printString
    ]

    stepperChanged: sender [
        level setIntegerValue: stepper integerValue
    ]

    "Writes a value into every control."
    fill: sender [
        nameField setStringValue: 'Alice'.
        secretField setStringValue: 'open sesame'.
        searchField setStringValue: 'tea'.
        combo setStringValue: 'Coffee'.
        notes setString: 'Two cups, please.'.
        datePicker setDateValue: (NSDate dateWithTimeIntervalSince1970: 0).
        checkbox setState: NSControlStateValueOn.
        radioSmall setState: NSControlStateValueOff.
        radioLarge setState: NSControlStateValueOn.
        toggle setState: NSControlStateValueOn.
        popup selectItemAtIndex: 2.
        segments setSelectedSegment: 1.
        colorWell setColor: NSColor systemOrangeColor.
        slider setDoubleValue: 80.
        self sliderChanged: slider.
        stepper setIntegerValue: 5.
        self stepperChanged: stepper.
        self nameChanged: nameField
    ]

    "Reads the value of every control."
    summary [
        | lines |
        lines := NSMutableArray new.
        lines add: 'name:     ' , nameField stringValue.
        lines add: 'secret:   ' , secretField stringValue.
        lines add: 'search:   ' , searchField stringValue.
        lines add: 'combo:    ' , combo stringValue.
        lines add: 'notes:    ' , notes string.
        lines add: 'date:     ' , datePicker dateValue description.
        lines add: 'checkbox: ' , checkbox state printString.
        lines add: 'radio:    ' , (radioSmall state = NSControlStateValueOn
            ifTrue: ['Small'] ifFalse: ['Large']).
        lines add: 'switch:   ' , toggle state printString.
        lines add: 'popup:    ' , popup indexOfSelectedItem printString , ' '
            , popup titleOfSelectedItem.
        lines add: 'segments: ' , segments selectedSegment printString.
        lines add: 'color:    ' , colorWell color description.
        lines add: 'slider:   ' , slider doubleValue printString.
        lines add: 'progress: ' , progress doubleValue printString.
        lines add: 'stepper:  ' , stepper integerValue printString.
        lines add: 'level:    ' , level integerValue printString.
        ^ lines componentsJoinedByString: (NSString stringWithFormat: '%c' with: 10)
    ]

    read: sender [
        report setString: self summary
    ]
]

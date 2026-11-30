"DateKit: small date helpers on NSDate, written in s-talk.
 Copy this folder into a project to use it. Dates use the current
 calendar and time zone; format: uses a fixed locale (en_US_POSIX)."

NSDate class extend [
    year: y month: m day: d [
        | c |
        c := NSDateComponents new.
        c setYear: y; setMonth: m; setDay: d.
        ^ NSCalendar currentCalendar dateFromComponents: c
    ]

    today [ ^ NSDate date beginningOfDay ]
]

NSDate extend [
    year [
        ^ NSCalendar currentCalendar component: NSCalendarUnitYear fromDate: self
    ]
    month [
        ^ NSCalendar currentCalendar component: NSCalendarUnitMonth fromDate: self
    ]
    day [
        ^ NSCalendar currentCalendar component: NSCalendarUnitDay fromDate: self
    ]
    dayOfWeek [
        "1 = Sunday ... 7 = Saturday (as NSCalendar counts)."
        ^ NSCalendar currentCalendar component: NSCalendarUnitWeekday fromDate: self
    ]

    addDays: n [
        ^ NSCalendar currentCalendar
            dateByAddingUnit: NSCalendarUnitDay value: n toDate: self options: 0
    ]
    addMonths: n [
        ^ NSCalendar currentCalendar
            dateByAddingUnit: NSCalendarUnitMonth value: n toDate: self options: 0
    ]
    addYears: n [
        ^ NSCalendar currentCalendar
            dateByAddingUnit: NSCalendarUnitYear value: n toDate: self options: 0
    ]

    beginningOfDay [ ^ NSCalendar currentCalendar startOfDayForDate: self ]

    daysUntil: aDate [
        "Calendar days from self to aDate (negative if aDate is earlier)."
        ^ (NSCalendar currentCalendar
            components: NSCalendarUnitDay
            fromDate: self beginningOfDay
            toDate: aDate beginningOfDay
            options: 0) day
    ]

    isEarlierThan: aDate [ ^ (self compare: aDate) = NSOrderedAscending ]
    isLaterThan: aDate [ ^ (self compare: aDate) = NSOrderedDescending ]

    format: pattern [
        | f |
        f := NSDateFormatter new.
        f setLocale: (NSLocale localeWithLocaleIdentifier: 'en_US_POSIX').
        f setDateFormat: pattern.
        ^ f stringFromDate: self
    ]
]

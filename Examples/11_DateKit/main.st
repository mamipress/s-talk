"DateKit demo. Run it with `stalk Examples/11_DateKit`, or open this
 directory in STalkApp. The library itself is the DateKit folder."

| xmas later jan31 newYear |
xmas := NSDate year: 2026 month: 12 day: 25.
Transcript showCr: (xmas format: 'yyyy-MM-dd EEEE').
Transcript showCr: {xmas year. xmas month. xmas day. xmas dayOfWeek} printString.

later := xmas addDays: 10.
Transcript showCr: (later format: 'yyyy/MM/dd').
jan31 := NSDate year: 2026 month: 1 day: 31.
Transcript showCr: ((jan31 addMonths: 1) format: 'MMM d, yyyy').

newYear := NSDate year: 2026 month: 1 day: 1.
Transcript showCr: (newYear daysUntil: xmas) printString.
Transcript showCr: (xmas isEarlierThan: later) printString.

Transcript showCr: 'today: ' , (NSDate today format: 'yyyy-MM-dd HH:mm').

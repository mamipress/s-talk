NSObject subclass: MarkdownConverter [
    "Converts Markdown text to HTML, one block at a time (headings, paragraphs,
     lists, tables, code blocks, quotes, images).
     Every block element gets a data-line attribute with its source line,
     and the headings are collected for the table of contents.
         c := MarkdownConverter new.
         html := c convert: '# Title'.      c headings."
    | headings codes headingRe listRe ruleRe tableRe codeRe imageRe linkRe boldRe |

    init [
        super init.
        headingRe := self re: '^(#{1,6})\s+(.*)$'.
        listRe := self re: '^(\s*)([-*+]|\d+\.)\s+(.*)$'.
        ruleRe := self re: '^\s*(-{3,}|\*{3,})\s*$'.
        tableRe := self re: '^\|?\s*:?-{3,}'.
        codeRe := self re: '`([^`]+)`'.
        imageRe := self re: '!\[([^\]]*)\]\(([^)\s]+)\)'.
        linkRe := self re: '\[([^\]]+)\]\(([^)\s]+)\)'.
        boldRe := self re: '\*\*(.+?)\*\*'.
        ^ self
    ]

    re: pattern [
        ^ NSRegularExpression regularExpressionWithPattern: pattern
            options: 0 error: nil
    ]

    "Dictionaries with the keys level, title, id and line, in document order."
    headings [ ^ headings ]

    convert: text [
        | html |
        headings := NSMutableArray new.
        codes := NSMutableArray new.
        html := NSMutableString new.
        html appendString: (self convertLines: (text componentsSeparatedByString: '
') base: 0).
        "Code spans were set aside as ⟦n⟧
         so that their contents were never treated as Markdown."
        codes doWithIndex: [:code :i |
            html replaceOccurrencesOfString: '⟦' , i printString , '⟧'
                withString: code options: 0 range: {0. html length}].
        "An escaped bar of a table row (see cells:), also inside code."
        html replaceOccurrencesOfString: '⟦bar⟧' withString: '|'
            options: 0 range: {0. html length}.
        ^ html
    ]

    "Each block method answers the index of the first line after its block,
     or nil if the block does not start here."
    convertLines: ls base: base [
        | html i next |
        html := NSMutableString new.
        i := 0.
        [i < ls size] whileTrue: [
            next := self blank: ls at: i.
            next isNil ifTrue: [next := self fence: ls at: i base: base into: html].
            next isNil ifTrue: [
                next := self heading: ls at: i base: base into: html].
            next isNil ifTrue: [next := self rule: ls at: i into: html].
            next isNil ifTrue: [
                next := self rawHTML: ls at: i base: base into: html].
            next isNil ifTrue: [next := self quote: ls at: i base: base into: html].
            next isNil ifTrue: [next := self table: ls at: i base: base into: html].
            next isNil ifTrue: [next := self list: ls at: i base: base into: html].
            next isNil ifTrue: [
                next := self paragraph: ls at: i base: base into: html].
            i := next].
        ^ html
    ]

    "--- blocks ---"

    blank: ls at: i [ ^ (self isBlank: (ls at: i)) ifTrue: [i + 1] ifFalse: [nil] ]

    fence: ls at: i base: base into: html [
        | j language |
        ((ls at: i) hasPrefix: '```') ifFalse: [^ nil].
        language := self trim: ((ls at: i) substringFromIndex: 3).
        html appendString: '<pre data-line="' , (base + i) printString
            , '"><code class="language-' , language , '">'.
        j := i + 1.
        [j < ls size and: [((ls at: j) hasPrefix: '```') not]] whileTrue: [
            html appendString: (self escape: (ls at: j)); appendString: '
'.
            j := j + 1].
        html appendString: '</code></pre>
'.
        ^ j + 1
    ]

    heading: ls at: i base: base into: html [
        | m level text id |
        m := self match: headingRe in: (ls at: i).
        m isNil ifTrue: [^ nil].
        level := (m rangeAtIndex: 1) length.
        text := (ls at: i) substringWithRange: (m rangeAtIndex: 2).
        id := 'h' , headings size printString.
        headings add: #{'level' -> level. 'title' -> (self plain: text).
                        'id' -> id. 'line' -> (base + i)}.
        html appendString: '<h' , level printString , ' id="' , id
            , '" data-line="' , (base + i) printString , '">'
            , (self inline: text) , '</h' , level printString , '>
'.
        ^ i + 1
    ]

    rule: ls at: i into: html [
        (self match: ruleRe in: (ls at: i)) isNil ifTrue: [^ nil].
        html appendString: '<hr>
'.
        ^ i + 1
    ]

    "A line that is already HTML (the book uses <img … width=…>
     for Retina screenshots) is passed through."
    rawHTML: ls at: i base: base into: html [
        ((ls at: i) hasPrefix: '<img ') ifFalse: [^ nil].
        html appendString: '<p data-line="' , (base + i) printString , '">'
            , (ls at: i) , '</p>
'.
        ^ i + 1
    ]

    quote: ls at: i base: base into: html [
        | j inner line |
        ((ls at: i) hasPrefix: '>') ifFalse: [^ nil].
        inner := NSMutableArray new.
        j := i.
        [j < ls size and: [(ls at: j) hasPrefix: '>']] whileTrue: [
            line := (ls at: j) substringFromIndex: 1.
            (line hasPrefix: ' ') ifTrue: [line := line substringFromIndex: 1].
            inner add: line.
            j := j + 1].
        html appendString: '<blockquote>'
            , (self convertLines: inner base: base + i) , '</blockquote>
'.
        ^ j
    ]

    table: ls at: i base: base into: html [
        | j |
        ((ls at: i) hasPrefix: '|') ifFalse: [^ nil].
        (i + 1 < ls size and: [(self match: tableRe in: (ls at: i + 1)) notNil])
            ifFalse: [^ nil].
        html appendString: '<table><thead><tr data-line="'
            , (base + i) printString , '">'.
        (self cells: (ls at: i))
            do: [:cell | html appendString: '<th>' , cell , '</th>'].
        html appendString: '</tr></thead><tbody>
'.
        j := i + 2.
        [j < ls size and: [(ls at: j) hasPrefix: '|']] whileTrue: [
            html appendString: '<tr data-line="' , (base + j) printString , '">'.
            (self cells: (ls at: j))
                do: [:cell | html appendString: '<td>' , cell , '</td>'].
            html appendString: '</tr>
'.
            j := j + 1].
        html appendString: '</tbody></table>
'.
        ^ j
    ]

    "The cells of one table row, already converted.
     Code spans are set aside first, so a | inside `code` does not split.
     \| stands for a bar that is not a column separator, in code as well."
    cells: line [
        | text |
        text := line stringByReplacingOccurrencesOfString: '\|'
            withString: '⟦bar⟧'.
        text := self trim: (self protect: text).
        (text hasPrefix: '|') ifTrue: [text := text substringFromIndex: 1].
        (text hasSuffix: '|')
            ifTrue: [text := text substringToIndex: text length - 1].
        ^ (text componentsSeparatedByString: '|')
            collect: [:cell | self format: (self trim: cell)]
    ]

    "Items may be nested by indentation, continue on indented lines,
     and contain indented code blocks."
    list: ls at: i base: base into: html [
        | items j m line item code |
        (self match: listRe in: (ls at: i)) isNil ifTrue: [^ nil].
        items := NSMutableArray new.
        j := i.
        [j < ls size and: [self continuesList: ls at: j]] whileTrue: [
            line := ls at: j.
            m := self match: listRe in: line.
            m notNil
                ifTrue: [
                    item := NSMutableDictionary new.
                    item at: 'indent' put: (m rangeAtIndex: 1) length.
                    item at: 'ordered' put:
                        (line substringWithRange: (m rangeAtIndex: 2)) length > 1.
                    item at: 'text' put: (NSMutableString stringWithString:
                        (line substringWithRange: (m rangeAtIndex: 3))).
                    item at: 'blocks' put: NSMutableString new.
                    item at: 'line' put: base + j.
                    items add: item.
                    j := j + 1]
                ifFalse: [
                    ((self trim: line) hasPrefix: '```')
                        ifTrue: [
                            code := NSMutableArray new.
                            code add: (self trim: line).
                            j := j + 1.
                            [j < ls size and: [
                                ((self trim: (ls at: j)) hasPrefix: '```') not]]
                            whileTrue: [
                                code add: (self outdent: (ls at: j)).
                                j := j + 1].
                            code add: '```'.
                            j := j + 1.
                            (item at: 'blocks') appendString: (self
                                convertLines: code base: base + j - code size)]
                        ifFalse: [
                            (self isBlank: line) ifFalse: [
                                (item at: 'text')
                                    appendString: (self joiner: (item at: 'text'));
                                    appendString: (self trim: line)].
                            j := j + 1]]].
        self render: items into: html.
        ^ j
    ]

    "True while line j still belongs to the list: an item, an indented line,
     or a blank line followed by one of those."
    continuesList: ls at: j [
        | line |
        line := ls at: j.
        (self match: listRe in: line) notNil ifTrue: [^ true].
        (self isBlank: line) ifFalse: [^ line hasPrefix: '  '].
        j + 1 < ls size ifFalse: [^ false].
        line := ls at: j + 1.
        ^ (self match: listRe in: line) notNil
            or: [(line hasPrefix: '  ') and: [(self isBlank: line) not]]
    ]

    render: items into: html [
        | stack tag |
        stack := NSMutableArray new.
        items do: [:item |
            [stack notEmpty and: [(item at: 'indent') < (stack last at: 'indent')]]
            whileTrue: [
                html appendString: '</li></' , (stack last at: 'tag') , '>'.
                stack removeLast].
            tag := (item at: 'ordered') ifTrue: ['ol'] ifFalse: ['ul'].
            "A bulleted list directly followed by a numbered one (or the reverse)
             is two lists."
            (stack notEmpty and: [(item at: 'indent') = (stack last at: 'indent')
                and: [(stack last at: 'tag') ~= tag]]) ifTrue: [
                html appendString: '</li></' , (stack last at: 'tag') , '>'.
                stack removeLast].
            (stack isEmpty or: [(item at: 'indent') > (stack last at: 'indent')])
                ifTrue: [
                    html appendString: '<' , tag , '>'.
                    stack add: #{'indent' -> (item at: 'indent'). 'tag' -> tag}]
                ifFalse: [html appendString: '</li>'].
            html appendString: '<li data-line="' , (item at: 'line') printString
                , '">' , (self inline: (item at: 'text')) , (item at: 'blocks')].
        [stack notEmpty] whileTrue: [
            html appendString: '</li></' , (stack last at: 'tag') , '>'.
            stack removeLast].
        html appendString: '
'
    ]

    paragraph: ls at: i base: base into: html [
        | j text |
        text := NSMutableString stringWithString: (self trim: (ls at: i)).
        j := i + 1.
        [j < ls size and: [(self startsBlock: ls at: j) not]] whileTrue: [
            text appendString: (self joiner: text);
                appendString: (self trim: (ls at: j)).
            j := j + 1].
        html appendString: '<p data-line="' , (base + i) printString , '">'
            , (self inline: text) , '</p>
'.
        ^ j
    ]

    startsBlock: ls at: j [
        | line |
        line := ls at: j.
        ^ (self isBlank: line) or: [(line hasPrefix: '```')
            or: [(line hasPrefix: '>') or: [(line hasPrefix: '|')
            or: [(line hasPrefix: '<img ')
            or: [(self match: headingRe in: line) notNil
            or: [(self match: listRe in: line) notNil
            or: [(self match: ruleRe in: line) notNil]]]]]]]
    ]

    "--- text inside a block ---"

    inline: text [ ^ self format: (self protect: text) ]

    "Replaces every `code` span by ⟦n⟧ and remembers its HTML;
     also \| (an escaped bar in a table)."
    protect: text [
        | result m |
        result := NSMutableString stringWithString: text.
        (codeRe matchesInString: text options: 0 range: {0. text length}) reverse
            do: [:each | | code |
                code := text substringWithRange: (each rangeAtIndex: 1).
                codes add: '<code>' , (self escape: code) , '</code>'.
                result replaceCharactersInRange: each range
                    withString: '⟦' , (codes size - 1) printString , '⟧'].
        (result rangeOfString: '\|') length > 0 ifTrue: [
            codes add: '|'.
            result replaceOccurrencesOfString: '\|'
                withString: '⟦' , (codes size - 1) printString , '⟧'
                options: 0 range: {0. result length}].
        ^ result
    ]

    format: text [
        | s |
        s := self escape: text.
        s := imageRe stringByReplacingMatchesInString: s options: 0
            range: {0. s length} withTemplate: '<img src="$2" alt="$1">'.
        s := linkRe stringByReplacingMatchesInString: s options: 0
            range: {0. s length} withTemplate: '<a href="$2">$1</a>'.
        ^ boldRe stringByReplacingMatchesInString: s options: 0
            range: {0. s length} withTemplate: '<strong>$1</strong>'
    ]

    "The text of a heading without its markup, for the table of contents."
    plain: text [
        | s |
        s := linkRe stringByReplacingMatchesInString: text options: 0
            range: {0. text length} withTemplate: '$1'.
        s := s stringByReplacingOccurrencesOfString: '`' withString: ''.
        ^ s stringByReplacingOccurrencesOfString: '**' withString: ''
    ]

    escape: text [
        | s |
        s := text stringByReplacingOccurrencesOfString: '&' withString: '&amp;'.
        s := s stringByReplacingOccurrencesOfString: '<' withString: '&lt;'.
        s := s stringByReplacingOccurrencesOfString: '>' withString: '&gt;'.
        ^ s stringByReplacingOccurrencesOfString: '"' withString: '&quot;'
    ]

    "--- small helpers ---"

    match: regex in: line [
        ^ regex firstMatchInString: line options: 0 range: {0. line length}
    ]

    trim: text [
        ^ text stringByTrimmingCharactersInSet:
            NSCharacterSet whitespaceCharacterSet
    ]

    isBlank: line [ ^ (self trim: line) length = 0 ]

    outdent: line [
        | s |
        s := line.
        [(s hasPrefix: ' ') and: [line length - s length < 4]]
            whileTrue: [s := s substringFromIndex: 1].
        ^ s
    ]

    "What to put between two source lines of one paragraph:
     nothing after Japanese text, a space otherwise."
    joiner: text [
        text length = 0 ifTrue: [^ ''].
        ^ (text characterAtIndex: text length - 1) > 255 ifTrue: [''] ifFalse: [' ']
    ]
]

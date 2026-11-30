"Markdown Reader: shows a folder of .md files with a table of contents,
 pictures and search (chapter 26).
 Open this directory as a project in STalkApp
 (`swift run STalkApp Examples/26_MarkdownReader`).
 Markdown.st converts Markdown to HTML, Library.st reads the folder and searches it,
 Reader.stui is the window, page.html the page template,
 ReaderController connects them.
 It starts with this repository's book/ folder if it is there,
 otherwise with docs/ (the language reference);
 Open Folder… chooses another."

| reader found |
reader := ReaderController open.
Smalltalk at: #TheReader put: reader.
found := nil.
#('../../book' '../../docs') do: [:each | | path |
    path := (ReaderController directory stringByAppendingPathComponent: each)
        stringByStandardizingPath.
    (found isNil and: [NSFileManager defaultManager fileExistsAtPath: path])
        ifTrue: [found := path]].
found isNil ifFalse: [reader openFolder: found].

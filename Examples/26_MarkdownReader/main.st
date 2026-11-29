"Markdown Reader: shows a folder of .md files with a table of contents,
 pictures and search (chapter 26).
 Open this directory as a project in STalkApp
 (`swift run STalkApp Examples/26_MarkdownReader`).
 Markdown.st converts Markdown to HTML, Library.st reads the folder and searches it,
 Reader.stui is the window, page.html the page template,
 ReaderController connects them.
 It starts with this repository's book/ folder if it is there;
 Open Folder… chooses another."

| reader book |
reader := ReaderController open.
Smalltalk at: #TheReader put: reader.
book := (ReaderController directory stringByAppendingPathComponent: '../../book')
    stringByStandardizingPath.
(NSFileManager defaultManager fileExistsAtPath: book)
    ifTrue: [reader openFolder: book].

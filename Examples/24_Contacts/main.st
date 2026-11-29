"Contacts: a list-and-detail database application on SQLite (chapter 24).
 Open this directory as a project in STalkApp
 (`swift run STalkApp Examples/24_Contacts`).
 SQLite.st wraps the C library, ContactStore holds the SQL,
 Contacts.stui is the window, ContactsController binds the two.
 While developing, the database file is created next to these files;
 in a packaged app (chapter 25) it goes to the Application Support folder,
 because the inside of an app bundle must not change."

| dataDirectory |
dataDirectory := sys isBundledApp
    ifTrue: [sys applicationSupportDirectory]
    ifFalse: [ContactsController directory].
Smalltalk at: #TheContacts put:
    (ContactsController openOn:
        (dataDirectory stringByAppendingPathComponent: 'contacts.sqlite')).

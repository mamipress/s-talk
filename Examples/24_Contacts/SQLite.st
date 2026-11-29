"A small wrapper around the SQLite C library (chapter 24).
 The C functions are declared once;
 after that they are globals, called with value:."

sys import: '/usr/lib/libsqlite3.dylib'.
sys cFunction: 'sqlite3_open' types: 'i*^^v'.                "path, sqlite3 **"
sys cFunction: 'sqlite3_close' types: 'i^v'.
sys cFunction: 'sqlite3_errmsg' types: '*^v'.
"db, sql, length, sqlite3_stmt **, tail"
sys cFunction: 'sqlite3_prepare_v2' types: 'i^v*i^^v^v'.
"stmt, index, text, length, destructor"
sys cFunction: 'sqlite3_bind_text' types: 'i^vi*iq'.
sys cFunction: 'sqlite3_bind_int64' types: 'i^viq'.
sys cFunction: 'sqlite3_bind_double' types: 'i^vid'.
sys cFunction: 'sqlite3_bind_null' types: 'i^vi'.
sys cFunction: 'sqlite3_step' types: 'i^v'.
sys cFunction: 'sqlite3_finalize' types: 'i^v'.
sys cFunction: 'sqlite3_column_count' types: 'i^v'.
sys cFunction: 'sqlite3_column_name' types: '*^vi'.
sys cFunction: 'sqlite3_column_type' types: 'i^vi'.
sys cFunction: 'sqlite3_column_int64' types: 'q^vi'.
sys cFunction: 'sqlite3_column_double' types: 'd^vi'.
sys cFunction: 'sqlite3_column_text' types: '*^vi'.
sys cFunction: 'sqlite3_last_insert_rowid' types: 'q^v'.
sys cFunction: 'sqlite3_changes' types: 'i^v'.

Error subclass: SQLiteError [ ]

NSObject subclass: SQLiteDatabase [
    "One open database file.
         db := SQLiteDatabase open: '/tmp/test.sqlite'.
         db execute: 'insert into t (name) values (?)' with: {'Alice'}.
         db query: 'select * from t where name like ?' with: {'%li%'}.
             (an array of dictionaries)
         db close."
    | handle path |

    SQLiteDatabase class >> open: aPath [ ^ self new openPath: aPath ]

    "A database that lives in memory only (handy for experiments)."
    SQLiteDatabase class >> inMemory [ ^ self open: ':memory:' ]

    openPath: aPath [
        | ref code |
        ref := STRef new.
        code := sqlite3_open value: aPath value: ref.
        handle := ref value.
        path := aPath.
        code = 0 ifFalse: [self fail: 'open ' , aPath].
        ^ self
    ]

    close [
        handle isNil ifTrue: [^ self].
        sqlite3_close value: handle.
        handle := nil
    ]

    path [ ^ path ]
    isOpen [ ^ handle notNil ]

    "--- running SQL ---"

    "Runs a statement that returns no rows (create, insert, update, delete).
     Answers the number of changed rows."
    execute: sql [ ^ self execute: sql with: #() ]

    execute: sql with: values [
        self query: sql with: values.
        ^ sqlite3_changes value: handle
    ]

    "Runs a select.
     Answers an array with one dictionary (column name -> value) per row."
    query: sql [ ^ self query: sql with: #() ]

    query: sql with: values [
        | statement rows |
        statement := self prepare: sql.
        rows := NSMutableArray new.
        [
            self bind: values to: statement.
            [(self step: statement) = 100]
                whileTrue: [rows add: (self rowOf: statement)]
        ] ensure: [sqlite3_finalize value: statement].
        ^ rows
    ]

    "The id of the row added by the last insert."
    lastInsertId [ ^ sqlite3_last_insert_rowid value: handle ]

    "--- the steps of one statement ---"

    prepare: sql [
        | ref code |
        handle isNil ifTrue: [SQLiteError signal: 'the database is closed'].
        ref := STRef new.
        code := sqlite3_prepare_v2 valueWithArguments: {handle. sql. -1. ref. nil}.
        code = 0 ifFalse: [self fail: sql].
        ^ ref value
    ]

    "Fills the ? placeholders, in order. The index of the first placeholder is 1."
    bind: values to: statement [
        values doWithIndex: [:v :i |
            | code |
            code := v isNil
                ifTrue: [sqlite3_bind_null value: statement value: i + 1]
                ifFalse: [v isString
                    ifTrue: [sqlite3_bind_text
                        valueWithArguments: {statement. i + 1. v. -1. -1}]
                    ifFalse: [v isInteger
                        ifTrue: [sqlite3_bind_int64
                            value: statement value: i + 1 value: v]
                        ifFalse: [sqlite3_bind_double
                            value: statement value: i + 1 value: v]]].
            code = 0 ifFalse: [self fail: 'bind value ' , (i + 1) printString]]
    ]

    "100 = a row is ready, 101 = done; anything else is an error."
    step: statement [
        | code |
        code := sqlite3_step value: statement.
        (code = 100 or: [code = 101]) ifFalse: [self fail: 'step'].
        ^ code
    ]

    rowOf: statement [
        | row |
        row := NSMutableDictionary new.
        0 to: (sqlite3_column_count value: statement) - 1 do: [:i |
            row at: (sqlite3_column_name value: statement value: i)
                put: (self column: i of: statement)].
        ^ row
    ]

    "Column types: 1 integer, 2 float, 3 text, 5 null."
    column: i of: statement [
        | type |
        type := sqlite3_column_type value: statement value: i.
        type = 1 ifTrue: [^ sqlite3_column_int64 value: statement value: i].
        type = 2 ifTrue: [^ sqlite3_column_double value: statement value: i].
        type = 5 ifTrue: [^ nil].
        ^ sqlite3_column_text value: statement value: i
    ]

    fail: what [
        SQLiteError signal: (sqlite3_errmsg value: handle) , ' (' , what , ')'
    ]
]

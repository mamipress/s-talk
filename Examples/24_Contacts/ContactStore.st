NSObject subclass: ContactStore [
    "The contacts table: every SQL statement of the application is in this class.
     Rows are dictionaries with the keys id, name, email, phone and note."
    | db |

    ContactStore class >> on: aPath [ ^ self new openOn: aPath ]

    openOn: aPath [
        db := SQLiteDatabase open: aPath.
        db execute: 'create table if not exists contacts (
            id integer primary key,
            name text not null,
            email text not null default '''',
            phone text not null default '''',
            note text not null default '''')'.
        ^ self
    ]

    close [ db close ]
    database [ ^ db ]

    count [ ^ (db query: 'select count(*) as n from contacts') first at: 'n' ]

    all [ ^ db query: 'select * from contacts order by name' ]

    "Rows where any column contains the text. An empty text answers every row."
    search: text [
        | pattern |
        text isEmpty ifTrue: [^ self all].
        pattern := '%' , text , '%'.
        ^ db
            query: 'select * from contacts
                    where name like ? or email like ? or phone like ? or note like ?
                    order by name'
            with: {pattern. pattern. pattern. pattern}
    ]

    find: id [
        | rows |
        rows := db query: 'select * from contacts where id = ?' with: {id}.
        ^ rows isEmpty ifTrue: [nil] ifFalse: [rows first]
    ]

    "Adds a row and answers its id."
    add: row [
        db
            execute: 'insert into contacts (name, email, phone, note)
                      values (?, ?, ?, ?)'
            with: {row at: 'name'. row at: 'email'.
                   row at: 'phone'. row at: 'note'}.
        ^ db lastInsertId
    ]

    update: id with: row [
        ^ db
            execute: 'update contacts set name = ?, email = ?, phone = ?, note = ?
                      where id = ?'
            with: {row at: 'name'. row at: 'email'.
                   row at: 'phone'. row at: 'note'. id}
    ]

    remove: id [ ^ db execute: 'delete from contacts where id = ?' with: {id} ]

    addSamples [
        #(  ('佐藤 花子' 'hanako@example.com' '03-5555-0101' '大学の同級生')
            ('鈴木 一郎' 'ichiro@example.com' '03-5555-0102' '')
            ('高橋 美咲' 'misaki@example.jp' '06-5555-0103' '大阪支社')
            ('田中 健' 'ken.tanaka@example.com' '03-5555-0104' 'テニス仲間')
            ('Alice Smith' 'alice@example.org' '+1 555 0105' 'London office')
            ('Bob Jones' 'bob@example.org' '+1 555 0106' '') ) do: [:each |
                self add: #{'name' -> (each at: 0). 'email' -> (each at: 1).
                            'phone' -> (each at: 2). 'note' -> (each at: 3)}]
    ]
]

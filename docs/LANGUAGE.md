# s-talk 言語リファレンス

日本語 | [English](LANGUAGE.en.md)

s-talk は macOS の Objective-C ランタイムを直接使う Smalltalk です。値はすべて ObjC オブジェクト、メッセージは
プリミティブ・Smalltalk で定義したメソッド・ObjC のメソッドのどれにも同じ書き方で届きます。

## 1. 式

```smalltalk
42  16r1F  -7  3.14  1e10          "整数 (64bit、溢れたら浮動小数) と浮動小数。どちらも NSNumber"
'it''s'  $a  #foo  #at:put:  #+    "文字列 (NSString)、文字 (長さ 1 の文字列)、シンボル"
#(1 $a 'x' #foo (2 3))  {1. 2 + 3}  #{#a -> 1. 'b' -> 2}    "リテラル配列 / 動的配列 / 辞書"
3 @ 4    0@0 extent: 10@20    0@0 corner: 5@5               "点 (NSPoint)、矩形 (NSRect)"
nil  true  false  self  super  thisContext
x := 3 + 4 * 2.                     "代入。二項は左から順 (算術の優先順位なし) → 14"
Transcript show: 'a'; cr; show: 'b'.    "カスケード"
[:x :y | | t | t := x + y. t * 2] value: 1 value: 2.     "ブロック"
| a b |                              "先頭の一時変数宣言 (ワークスペースでは宣言不要)"
```

メッセージの優先順位: 単項 > 二項 > キーワード。文は `.` で区切り、コメントは `"…"`。

## 2. Smalltalk-80 との違い

- **添字は 0 始まり** (`#(10 20) at: 0` → 10)。
- **nil へのメッセージはエラー** (`isNil` `notNil` `ifNil:` `printString` `==` `=` `class` など少数を除く)。`nil class` は `UndefinedObject`。
- 例外は巻き戻し型のみ: `on:do:` `ensure:` `ifCurtailed:` `signal` `signal:` `return:` `retry` `pass`。`resume:` は無い。
  ハンドラより先に `ensure:` ブロックが走る。例外セット `ZeroDivide, KeyNotFound`。
- 階層: `Exception` ─ `Error` ─ (`ZeroDivide` `MessageNotUnderstood` `SyntaxError` (─ `NameCollision`) `ObjCException` `CocoaError` `TypeMismatch`
  `IndexOutOfBounds` `KeyNotFound` `BlockCannotReturn`)、`Exception` ─ `Interrupted` (⌘.、`on: Error do:` では捕まらない)。
  `Error subclass: MyError [ ]` で独自の例外を作れる。
- デバッガ (8 章) は、捕まえる `on:do:` が無いエラーで**巻き戻す前に**止まる。止まったフレームから「やり直す」(restart) と
  「値を返す」(return) ができるが、**やり直しは副作用を元に戻さない** (それまでの代入や送信はそのまま)。
  `resume:` (止まったエラーをその場から続ける) は無い。`halt` / `halt: '理由'` はどのオブジェクトにも送れ、デバッガがあれば止まり、
  無ければ何もしない。デバッガで Terminate した評価は例外ではない形で外へ出る (`on: Error do:` でも `on: Exception do:` でも
  捕まらず、ツールは報告しない。`ensure:` は走る)。デバッガの Restart / Return / Terminate で巻き戻っている途中に `ensure:` /
  `ifCurtailed:` のブロックの中で起きたエラーは、デバッガで止まらず 1 行の警告になり、巻き戻しはそのまま続く。
- `become:` 無し、任意精度整数無し、イメージ無し (`.st` ファイルが正)。
- `true` / `false` は NSNumber の真偽値。シンボルは同一性で比較 (`#a = 'a'` は false)。
- コレクションに nil を入れると NSNull として格納し、取り出すと nil。
- 小文字の未宣言の変数はワークスペース変数 (宣言不要)。ホストが `setGlobal` した小文字のグローバルや C 関数も名前で参照できる。

## 3. メッセージの解決順

1. 受け手の種別 (数値・文字列・配列・辞書・ブロック・クラス…) ごとのプリミティブ (`+` `at:` `do:` `collect:` `ifTrue:` …)。
   ブロックリテラルを渡す制御構造 (`ifTrue:` `whileTrue:` `to:do:` `and:` …) はインライン展開。
2. Smalltalk で定義したメソッド (クラス定義と `extend`)。クラス階層に沿って探す。
3. 汎用オブジェクトのプリミティブ (`printString` `=` `==` `->` `isNil` `perform:` `respondsTo:` …)。
4. ObjC ランタイム (libffi 経由。頻出の型は型付きの高速パス)。
5. どれにも無ければ `MessageNotUnderstood` (近いセレクタの候補つき)。

Cocoa の名前 (`objectAtIndex:` `count` など) はプリミティブが横取りしないので、そのまま ObjC のメソッドになる。

## 4. ObjC との橋渡し

- キーワードメッセージ = ObjC セレクタ: `dict setObject: 1 forKey: 'k'` → `setObject:forKey:`。
- 引数・戻り値の変換は型エンコーディングに従う:

| 型 | Smalltalk 側 |
|---|---|
| `@` `#` | オブジェクト / クラス (nil 可) |
| `B` `c` | 真偽値 (引数は整数も可) |
| `c C s S i I l L q Q` | 整数 (範囲外はエラー) |
| `f d` | 数値 |
| `:` | シンボル (または文字列) |
| `*` | 文字列 |
| `{…}` | NSValue (`x` `y` `width` `origin` などで読める)、または数の配列 `{0. 0. 10. 20}` |
| `^T` | `STRef new` (出力引数、`value` で読む)、`STPointer`、NSData |
| `@?` | ブロック (シグネチャは API メタデータから。無い API では `aBlock asBlock: 'v@?@'`) |
| `v` | nil |

- 所有権は自動 (alloc/new/copy/mutableCopy は +1、init は受け手を消費)。ObjC 例外は `ObjCException`、
  末尾の `error:` に nil を渡すと NSError を `CocoaError` に変換。
- 可変長: `NSString stringWithFormat: '%d-%@' with: 3 with: 'x'`。C 関数: `NSMakeRect value: 0 value: 0 value: 10 value: 20`。
- ブロックを渡した API からのコールバック内の `^` やエラーは、その API 呼び出しから再送出される (保留中の巻き戻し)。

### SDK の定数・enum・C 関数・ブロックの型 (API メタデータ)

macOS SDK のヘッダから抜き出した表を処理系に同梱している。対象は Foundation、AppKit、CoreGraphics、QuartzCore、
CoreFoundation、CoreText、WebKit、CoreData、CoreImage、ImageIO、UniformTypeIdentifiers、UserNotifications、CoreLocation、
MapKit、PDFKit、AVFoundation (AVFAudio、CoreMedia を含む)、AVKit と、libc の `math.h` `stdlib.h` `string.h`、libdispatch、
ObjC ランタイム。ブロックの型だけは、ほかに約 30 のフレームワーク (Photos、Vision、CloudKit、StoreKit、SpriteKit など) も含む。

- **enum の値と数値定数は、名前をそのまま書ける**。普通のグローバル名で、値は数:

  ```smalltalk
  NSUTF8StringEncoding.                                    "→ 4"
  NSWindowStyleMaskTitled | NSWindowStyleMaskClosable.      "→ 3"
  (anArray indexOfObject: x) = NSNotFound
  NSWindow alloc initWithContentRect: (0@0 extent: 400@300)
      styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
      backing: NSBackingStoreBuffered defer: false
  ```

  フラグは二項演算子 `|` で合わせ、`&` で調べる (`bitOr:` `bitAnd:` と同じ。整数どうしのみ。真偽値の `|` `&` は従来どおり)。
  二項演算子はキーワードメッセージより先に結合するので、上の例に括弧は要らない。
  `M_PI`、`NSIntegerMax`、`NSTimeIntervalSince1970`、`DISPATCH_TIME_NOW` など、値が定数のマクロも同じように使える。
  `Int64` に収まらない符号なしの値 (`NSUIntegerMax`、`NSEventMaskAny`) は Float になる (引数として渡すことはできる)。
  `YES` `NO` は無い (`true` `false` を使う)。
- **公開されている定数** (`NSFontAttributeName`、`NSRunLoopCommonModes`、`NSWindowWillCloseNotification`、`NSZeroRect`、
  `kCFBooleanTrue` …) も名前で書ける。値は読み込み済みのフレームワークから取る。フレームワークが読み込まれていないと
  `constant 'NSFontAttributeName' belongs to AppKit, which is not loaded (try sys import: 'AppKit')` のエラー
  (`stalk` CLI は AppKit を読み込まない。数値の enum は読み込み無しで使える)。
  CoreFoundation の参照型の定数 (`kCTFontAttributeName` など) はオブジェクトとして得られ、辞書のキーにできる。
- **名前の優先順位**: 一時変数・インスタンス変数 → ワークスペース変数 (代入済みのもの) → `Smalltalk at:put:` のグローバル →
  クラス → API メタデータの定数 → C 関数。自分で定義した名前が常に勝つ。
- **C 関数は宣言なしで呼べる**: `cbrt value: 27`、`hypot value: 3 value: 4`、`CGRectGetMaxX value: r`、
  `CFStringGetLength value: 'hello'` (CoreFoundation の参照型の引数にはオブジェクトを渡せる)。
  型を自分で決めたいときは従来どおり `sys cFunction: 'cbrt' types: 'dd'` (こちらが優先)。対象外のライブラリの関数
  (`getuid` など) は従来どおり宣言が要る。次のものは呼べない:
  - ヘッダでインライン定義されている関数 (`NSSwapShort`、`CGVectorMake`、`NSEventMaskFromType` など。`… declares it inline in its headers`
    のエラー)。`NSMakeRect` `NSMakeRange` `NSMaxRange` `CGRectMake` `dispatch_get_main_queue` など、シムが包んでいる 20 個は呼べる。
  - 関数形式のマクロ (`NSLocalizedString`、`CFSTR`、`MIN` など。表に無いので未定義の名前になる)。
  - 可変長引数の関数は固定引数だけを渡せる (追加の引数を渡せるのは `NSLog` と `printf`)。
- **ブロックの型**: ブロックを取るメソッド・関数のブロック引数の型が表にあれば、それを使う。`asBlock:` は要らない:

  ```smalltalk
  re enumerateMatchesInString: 'a1b22' options: 0 range: {0. 5}
      usingBlock: [:match :flags :stop | r add: match range].
  NSTimer scheduledTimerWithTimeInterval: 1 repeats: true block: [:timer | …].
  dispatch_sync value: queue value: [ … ]
  ```

  同じセレクタでもクラスによって型が違う場合 (`enumerateObjectsUsingBlock:` は NSArray と NSSet で違う) は、受け手のクラスで選ぶ。
  **表に無い API に、引数のあるブロックを渡すとエラーになる** (`the block type of this parameter is not known …`)。
  以前は全引数をオブジェクトとみなして呼び出し、`BOOL *` のような引数で落ちることがあった。その場合は型を明示する:
  `[:token | …] asBlock: 'v@?i'`。引数の無いブロック `[ … ]` は、型が分からなくてもそのまま渡せる。
- 調べる: `sys apiNames: 'NSWindowStyleMask'` (その接頭辞で始まる定数・enum・関数の名前の配列。最大 1000 件)、
  `sys apiInfo: 'NSUTF8StringEncoding'` (→ `'NSUTF8StringEncoding = 4 (enum, Foundation)'`。関数なら型、
  ブロックを取るセレクタなら `sys apiInfo: 'sortedArrayUsingComparator:'` でブロックの型。表に無ければ nil)。

### 型エンコーディング早見表

| 書き方 | 意味 | | 書き方 | 意味 |
|---|---|---|---|---|
| `v` | void | | `@` | id |
| `B` | BOOL (arm64) | | `#` | Class |
| `q` / `Q` | NSInteger / NSUInteger | | `:` | SEL |
| `i` / `I` | int / unsigned | | `d` / `f` | double / float |
| `{CGPoint=dd}` | NSPoint | | `{CGSize=dd}` | NSSize |
| `{CGRect={CGPoint=dd}{CGSize=dd}}` | NSRect | | `{_NSRange=QQ}` | NSRange |
| `^v` | void * | | `^@` | id * |

メソッドの型は `<戻り値>@:<引数…>` (例 `'d@:q'` は `- (double)foo:(NSInteger)n`)。

## 5. クラス定義 (ファイル・ワークスペース共通)

```smalltalk
NSObject subclass: Counter [
    "クラスコメント"
    | count step |                     "インスタンス変数 (スロット)"
    <protocol: NSCopying>              "採用プロトコル"
    Instances := 0.                    "クラス変数 (初回だけ初期化)"

    Counter class >> new [ Instances := Instances + 1. ^ super new ]
    init [ super init. count := 0. step := 1. ^ self ]
    increment [ count := count + step ]          "^ が無ければ self を返す"
    count [ ^ count ]
    + other [ ^ count + other count ]            "二項メソッド"
    ratio [ <types: 'd@:'> ^ count / 10 ]         "ObjC から呼ばれるときの型を明示"
    copyWithZone: zone [ ^ Counter new ]          "型は NSCopying から"
    description [ ^ 'Counter(' , count printString , ')' ]    "ObjC の %@ や printString に使われる"
]

Counter subclass: Fast [ init [ super init. step := 10. ^ self ] ]
NSString extend [ shout [ ^ self uppercaseString , '!' ] ]
NSString class extend [ hello [ ^ 'hello' ] ]
```

- 作られるのは本物の ObjC クラス。メソッドは ObjC からも呼べる (`performSelector:`、KVC、デリゲート、target/action、
  `NSSet` の `isEqual:`/`hash`、`sortedArrayUsingSelector:` の `compare:` (`<types: 'q@:@'>` が必要) など)。
- メソッドの型: `<types:>` → スーパークラスの同名メソッド → `<protocol:>` のプロトコル → スーパークラスが採用するプロトコル →
  既定 (全部 id)。`drawRect:` `mouseDown:` `numberOfRowsInTableView:` などは自動で正しい型になる。
- インスタンス変数は KVC で読み書きでき (`obj valueForKey: 'count'`)、`setCount:` セッターが自動で付く (nib のアウトレット用。
  同名メソッドを書けばそちらが優先)。観測中のオブジェクトへのスロット代入は KVO に通知される。
- 同じ定義を評価し直すと再定義: 既存のインスタンスもすぐ新しいメソッドを使う。インスタンス変数の追加・削除可。
  スーパークラスの変更とメソッドの型の変更は再起動が必要。
- 定義できないセレクタ: `retain` `release` `autorelease` `dealloc` `retainCount` `allocWithZone:` `respondsToSelector:`
  `valueForUndefinedKey:` `setValue:forUndefinedKey:` ほか。
- メソッド内では未宣言の小文字の変数に代入できない (一時変数・インスタンス変数・クラス変数として宣言する)。

## 6. ファイルとプロジェクト

- `sys fileIn: 'Counter.st'` / `stalk Counter.st`: 定義と文を上から順に評価。
- `sys fileInDirectory: 'MyApp'` / `stalk MyApp` / STalkApp の File ▸ Open Project… / `STalkApp MyApp`:
  `Packages/` のパッケージを先に読み (下の「パッケージ」)、次に `*.st` を再帰的に、スーパークラスが先になる順に読み込み、`main.st` を最後に実行。
- プロジェクトはファイルを監視し、変更されたファイルを再読み込みする。**再読み込みではクラス定義と extend だけを適用し、
  トップレベルの文は再実行しない**。失敗したら以前の定義のまま。
- **名前の衝突**: 同じプロジェクト (`sys fileInDirectory:` なら同じフォルダ) の 2 つのファイルが、同じ名前のクラスを定義したり、
  同じクラスの同じ側に同じメソッドを定義したり (`extend` どうし、`extend` とクラスの本体) するとエラー (`NameCollision`)。
  - 読み込み時: 衝突したファイルは両方とも読まない (関係のないファイルは読む)。エラーは両方の場所を示す:
    `Helper is defined in both LibA/A.st:1 and LibB/B.st:1`、`NSString>>shout is defined in both …`、`NSString class>>hello …`。
    `stalk MyApp` は 0 以外で終わる。
  - 再読み込み・Accept・プロジェクトの中のファイルへの `sys fileIn:`: 何も適用せず、以前の定義のまま。
  - クラスを別のファイルへ移すときは、先に元のファイルから外して保存し、次に移し先を保存する (逆の順ではエラーになる)。
  - 同じファイルの中の重なり、ワークスペースでの再定義、別のプロジェクトやプロジェクトの外のファイルからの再定義は、
    今までどおり後のものが勝つ。
- IDE のプロジェクトウィンドウ: アウトライン (ファイル / クラス / メソッド。パッケージは下の「Packages」の節に、パッケージ → ファイル →
  クラス → メソッド)、Accept (⌘S: 保存して適用)、エラー欄、New Class…。名前の衝突のエラーは、2 つの場所 (`A.st:1` と `B.st:2`) を
  クリックで開ける。
- 自分の `stalk.json` を持つサブフォルダ (手元に置いたパッケージの元など) は、そのプロジェクトのファイルとしては読まない。

### パッケージ

ほかの人が書いたクラスと拡張を、プロジェクトの `Packages/` に取り込んで使う仕組み。中央の登録所は無く、Git の URL + タグ、
ZIP、手元のフォルダで指す。

```
MyApp/
    stalk.json        依存の宣言 (手で書くか stalk pkg add が書く)
    stalk.lock        取得した結果 (stalk pkg が書く。Git に入れる)
    main.st
    Packages/         取得したパッケージ (Git に入れるのを勧める)
        DateKit/
            stalk.json
            DateKit.st
```

**`stalk.json`** (アプリにもパッケージにも同じ形式。キーをソートした JSON。s-talk が書いたものは読んで書き直してもバイト単位で同じ):

```json
{
  "dependencies": {
    "DateKit": { "git": "https://github.com/someone/stalk-datekit", "version": "^1.2.0" },
    "Pinned": { "git": "https://github.com/someone/pinned", "rev": "main" },
    "Zipped": { "zip": "https://example.com/zipped-1.0.zip" },
    "Local": { "path": "../shared/Local" }
  },
  "description": "…", "license": "MIT", "name": "Contacts", "prefix": ["CT"], "stalk": ">=0.5", "version": "1.0.0"
}
```

| キー | 意味 |
|---|---|
| `name` | パッケージの名前 (`Packages/` の下のフォルダ名)。英数字で始まり、英数字と `-` `_`。依存として書いた名前と一致すること |
| `version` | 版 `major.minor.patch`。Git のタグ `v1.2.0` か `1.2.0` が対応する |
| `dependencies` | 名前 → 取得元。`git` + `version` (範囲)、`git` + `rev` (コミット・タグ・ブランチで固定)、`zip` (URL か手元のファイル)、`path` (手元のフォルダ) のどれか |
| `stalk` | 必要な s-talk の版の範囲 (今の版は `0.5.0`) |
| `description` `license` `prefix` | 説明、ライセンス、クラス名の接頭辞 (今は記録するだけ) |

- 版の範囲: `^1.2.0` (1.2.0 以上 2.0.0 未満。`^0.3.1` は 0.3.x、`^0.0.3` は 0.0.3 だけ)、`~1.2.0` (1.2.x)、`>=1.0`、`1.2.3` (その版だけ)。
- パッケージの版は名前ごとに 1 つ (クラスは本物の ObjC クラスなので、1 つのプロセスに同じ名前は 1 つ)。要求が両立しなければ
  取得の時点でエラーになり、誰がどの範囲を要求しているかを示す。後戻りして別の組み合わせを探すことはしない。
- 相対パスの `path` と手元の `zip` は、アプリの `stalk.json` では プロジェクトのフォルダから、`path` で取り込んだパッケージの中では
  そのパッケージの元のフォルダから数える。Git や ZIP から来たパッケージは、相対パスの依存を持てない。

**コマンド** (プロジェクトのフォルダで実行するか、`--project DIR`):

| コマンド | すること |
|---|---|
| `stalk pkg add <Git の URL / ZIP の URL かファイル / フォルダ> [--version 範囲 \| --rev REV] [--name 名前]` | `stalk.json` に足して取得する。Git で範囲を省くと、最新のタグ `^x.y.z` |
| `stalk pkg install` | `stalk.json` と `stalk.lock` に合わせて `Packages/` を作る (lock の版を使う。欠けているものだけ取得) |
| `stalk pkg update [名前…]` | 範囲の中の最新の版に上げて lock を書き換える (名前を省くと全部) |
| `stalk pkg remove 名前` | 外す。ほかのパッケージが依存していればエラー |
| `stalk pkg list` | 入っているものと状態 (`ok`、`modified locally`、`missing`、`not in stalk.lock`、`not required`、`not installed`) |
| `stalk pkg check` | 取得せずに、`stalk.lock` と `Packages/` の一致、名前の衝突、ObjC のメソッドを置き換えるパッケージを調べる。問題があれば 0 以外で終わる |

- `--dry-run` は計画 (追加・更新・削除、増えるクラス、Cocoa などの既存のクラスへの拡張、衝突、置き換え) を出すだけで何も変えない。
- 書き込む前に、変更後のプロジェクト全体で名前の衝突と、パッケージが ObjC のクラスに元からあるメソッドを置き換えないか (下の規則 7。
  読み込みと同じ判定) を調べる。どちらかがあれば、それぞれの見出し (`Name collisions (nothing was changed):`、
  `Packages may not replace methods of Objective-C classes (nothing was changed):`) の下に並べ、`Packages/`、`stalk.json`、`stalk.lock` を一切変えずに
  終わる (0 以外)。書き込みは、隣の一時フォルダに全部を作ってから入れ替える。
- 手で変更したパッケージ (`stalk.lock` の sha256 と中身が違う) と、lock に無いフォルダは、置き換える前に止まる。`--force` で置き換える。
- Git の取得には `git` コマンドが要る (無ければコマンドラインツールを案内する)。`zip` と `path` は `git` 無しで動く。
  取得したものは `~/Library/Caches/s-talk/packages/` (環境変数 `STALK_PACKAGE_CACHE` で変更可) に置く。
- パッケージに入れられるのは `.st`、`.stui`、資源のファイルだけ。Swift のファイルとシンボリックリンクを含むパッケージは取り込めない。
  ドットで始まるファイルと、パッケージの直下の `Packages/` はコピーしない。ZIP は、展開先の外を指す項目 (`..`、絶対パス) や
  シンボリックリンクを含むものを拒む。中身が 1 つのフォルダだけの ZIP (GitHub の形) は、その中をパッケージとする。
- **取得のときも、読み込みのときも、パッケージのコードは自動では何も実行されない** (インストール時のスクリプトという仕組みは無い)。
  ただし読み込んだパッケージのクラスと拡張は、アプリと同じ権限で動く。

**読み込みの規則** (`stalk MyApp`、`sys fileInDirectory:`、IDE で開く、配布用アプリ。`stalk pkg` が無くても同じ):

1. `Packages/` の下の各フォルダが 1 つのパッケージ (`stalk.json` が無ければ依存の無いパッケージ)。
   `Packages/` の直下に置いたファイルはどのパッケージにも属さず、読まない。
2. パッケージを、`stalk.json` の `dependencies` の名前に従い、依存される側から読む。パッケージの中のファイルの順は通常と同じ
   (スーパークラスが先)。パッケージの中の `main.st` は特別扱いしない。
3. **パッケージのファイルは定義 (クラス定義と `extend`) だけを適用し、トップレベルの文は実行しない。** 文があると
   Transcript に `Base.st in package DateKit: 1 top-level statement not run` と出る。初期化が要るパッケージは、
   利用者が呼ぶクラスメソッド (`DKCalendar setUp` など) を用意する。
4. その後で、アプリのファイルを今までどおり読む (`main.st` が最後)。
5. `stalk.lock` (無ければアプリの `stalk.json` の `dependencies`) に書いてあるパッケージのフォルダが `Packages/` に無い
   (`package Greeting is not installed (it is listed in stalk.lock); run \`stalk pkg install\``。無いものをまとめて 1 つ。それに依存するパッケージも
   読まず、同じ文に `so X is not loaded either` と添える)、パッケージの依存が `Packages/` に無い
   (`… depends on X, which is not in Packages/; run \`stalk pkg install\``)、依存が循環している、`Packages/` の下の `stalk.json` が読めない、のいずれもエラー。`sys fileInDirectory:` と `stalk MyApp` は何も実行せずに止まる。IDE ではエラー欄に出て、
   関係のないパッケージとアプリは読む。
6. 名前の衝突の検査は、パッケージとアプリのすべてのファイルをまとめて行う。
7. パッケージの拡張が、ObjC のクラスに元からあるメソッドを置き換えるのは **エラー** (アプリでは警告)。そのファイルは何も適用されない。
   クラス側 (`NSString class extend [ string [ … ] ]`) も同じ。s-talk で定義したクラス (ほかのパッケージやアプリのもの) への拡張は対象外。
   `stalk pkg` と IDE の確認のシートは、取り込む前に同じ判定で見つけて止まる。

- パッケージが自分のフォルダ (`.stui` や資源) を知るには、クラス変数に `sys currentFile stringByDeletingLastPathComponent` を
  入れておく書き方 (クラス定義の一部なので、パッケージでも実行される) か、`sys packageDirectory: 'DateKit'` を使う。
- 配布用アプリ (`Packaging/make-app.sh`、Xcode の App、File ▸ Export as Application…) は、`.gitignore` に書いてあっても
  `Packages/` を同梱する。`stalk.lock` があって `Packages/` と合わない (欠けている、変更されている) ときはアプリを作らずに止まる。

**IDE の Packages ウィンドウ** (File ▸ Packages…。前面のプロジェクトが対象。アウトラインの Packages の節をダブルクリックしても開く):

- 表は Name / Version / Source / Status。状態は `ok`、`update available (x.y.z)`、`modified locally` (`stalk.lock` の sha256 と中身が違う)、
  `missing`、`not in stalk.lock`、`not required`、`collision`。下に選んだパッケージの説明、ライセンス、取得元、クラス、拡張 (クラスごとの
  メソッドの数)、依存 (Depends on / Required by)。
- ボタンは Add… / Remove / Check for Updates / Update / Update All / Install (`stalk pkg` の add / remove / update / install と同じ)。
  Install は `stalk.json`・`stalk.lock`・`Packages/` が合わないときだけ押せる。Check for Updates は Git の版の一覧を取る (ネットワークを使う。
  開いただけでは調べない)。
- 取得の間は進み具合と Cancel を出す。書き込む前に必ず確認のシート (Confirm Package Changes) で、増減するパッケージと版、新しいクラス、
  既存のクラス (Cocoa) への拡張、名前の衝突 (両方の場所。クリックで開く)、Cocoa のクラスのメソッドの置き換え (その場所。クリックで開く) を見せる。
  衝突か置き換えがあれば Apply を押せない。
- 適用した後、追加・更新したパッケージはその場で読み込む (定義だけ。プロジェクトの再読み込みと同じ衝突の検査)。外したパッケージと、
  更新で無くなったクラスやメソッドは、s-talk を終了するまで動いている世界に残る (クラスは外せない)。プロジェクトウィンドウにその旨が出る。
- パッケージのファイルを開くと、エディタの上に `Greeting 1.0.0 — a package file. Changes are lost when the package is updated.` の帯が出る。
  Accept の前に確認があり (Change Anyway / Cancel)、変更するとそのパッケージは `modified locally` になる。

## 7. `sys` と組み込みオブジェクト

| メッセージ | 内容 |
|---|---|
| `sys fileIn: path` / `sys fileInDirectory: dir` | ファイル / ディレクトリを読み込む |
| `sys loadNib: path owner: obj` | nib (または xib) を読み込みトップレベルオブジェクトの配列を返す (IDE / STalkKit) |
| `sys loadUI: path owner: obj` | `.stui` を読み込み、ウィンドウを作ってオーナーに接続した UI (`ui window` / `ui at: 'id'` / `ui show` / `ui warnings`) を返す (STalkUI) |
| `sys loadUI: path` | オーナー無しで読み込む (接続しない) |
| `sys editUI: path` | UI ビルダーで開く (無ければ新しい文書。IDE / STalkBuilder) |
| `sys import: 'WebKit'` | フレームワークを読み込む |
| `sys cFunction: name types: enc` | C 関数を宣言 (API メタデータにある関数は宣言不要。4 章) |
| `sys cFunction: name` | 宣言済み・組み込み表・API メタデータの C 関数を名前で得る |
| `sys apiNames: 'NSWindowStyleMask'` | その接頭辞で始まる SDK の定数・enum・C 関数の名前 (配列、最大 1000 件) |
| `sys apiInfo: 'NSUTF8StringEncoding'` | 名前 (またはブロックを取るセレクタ) の説明の文字列。値、型、フレームワーク。無ければ nil |
| `sys evaluate: string` | 文字列をコンパイルして評価 |
| `obj halt` / `obj halt: '理由'` / `sys halt` | デバッガがあればそこで止まる (Debug on Error の設定に関係なく)。無ければ何もしない。受け手を返す |
| `sys debugOnError` / `sys debugOnError: true` | 捕まえる人のいないエラーでデバッガを開くか。`true` を送るとデバッガが付いていなければ付ける (IDE と組み込み先。配布アプリでは開発者モードのときだけ) |
| `sys inspect: obj` / `sys browse: cls` / `sys showWorkspace` | ツール (IDE) |
| `sys objcSend: #sel to: obj withArguments: {…}` | ObjC ランタイム経由で送る (Smalltalk の表を通らない) |
| `sys methodTypes: #sel for: obj` | 型エンコーディング |
| `sys millisecondsToRun: [...]` / `sys runLoopFor: secs` | 計測 / ランループを回す |
| `sys physFootprint` / `sys currentFile` / `sys version` | メモリ / 読み込み中のファイル / 版 (`s-talk 0.5.0`。`stalk.json` の `stalk` と比べる版も 0.5.0) |
| `sys packageDirectory: 'DateKit'` | 読み込んだプロジェクトの `Packages/DateKit` のパス。無ければエラー |
| `sys isBundledApp` | `Packaging/make-app.sh` で作ったアプリの中なら true (IDE と CLI では false) |
| `sys resourcePath` | プロジェクトのフォルダ。配布アプリではバンドル内の `Contents/Resources/Project` (読み取り専用として扱う)。それ以外では読み込み中のファイルのフォルダ、無ければ作業ディレクトリ |
| `sys applicationSupportDirectory` | `~/Library/Application Support/<バンドル ID>/` を (無ければ作って) 返す。バンドル ID が無いとき (`swift run` で起動した IDE、CLI) はプロセス名。アプリが裏で持つデータの置き場所 |
| `Transcript show: / showCr: / cr / tab` | 出力 |
| `Smalltalk at: #Name put: v` / `at:` | グローバル |
| `button onAction: [:sender | ...]` | NSControl / NSMenuItem にブロックを結ぶ |

## 8. IDE の操作

Do it ⌘D / Print it ⌘P / Inspect it ⌘I (選択範囲または現在行)、Accept ⌘S (プロジェクトエディタ)、Interrupt ⌘.
(評価中の無限ループを止める)、Class Browser ⇧⌘B (Smalltalk のクラスは ◆、拡張のある ObjC クラスは + で表示し、
メソッドのソースと「Open in Editor」)、Transcript ⇧⌘T。
コードエディタの右クリック (コンテクストメニュー) の先頭にも Do it / Print it / Inspect it / Quick Help が入る。

コードエディタ (ワークスペース、プロジェクトエディタ、インスペクタの評価欄に共通):

| 操作 | キー | 内容 |
|---|---|---|
| 補完 (Complete) | Esc または ⌃Space | 式の先頭では変数・グローバル・クラス名、レシーバの後ろではセレクタの一覧を開く。↑ ↓ で選び Return / Tab で確定、Esc で閉じる。打ち続けると絞り込む |
| プレースホルダ | Tab / ⇧Tab | キーワードセレクタは `setObject: ‹object› forKey: ‹key›` の形で入る。最初の `‹…›` が選択されているのでそのまま打ち、Tab で次へ |
| クイックヘルプ (Quick Help) | ⌃⌘? または ⌥ クリック | キャレット位置のセレクタ・クラス・変数について、型シグネチャ、宣言しているクラス、Smalltalk メソッドの場所とコメント、スーパークラスの連鎖などを表示。「Open in Class Browser」「Search Apple Documentation」ボタンつき |
| 改行 | Return | 現在行のインデントを引き継ぐ |

- 補完はコードを評価しない。レシーバがクラス名、値の入ったワークスペース変数・グローバル、リテラル、`Class new`、クラス定義の中の
  `self` / `super` のときは、そのクラスのメッセージ (ObjC のメソッド、Smalltalk で定義したメソッド、`do:` `at:` などのプリミティブ) だけが出る。
  それ以外は、打った文字で始まるセレクタが全体から出る (一覧の下端にどちらかが表示される)。
- クラス定義の中では、インスタンス変数、メソッドやブロックの引数、一時変数も候補になる。
- キャレットが括弧や引用符の隣にあると、対になる相手と一緒に背景色で示される。
- ワークスペースやプロジェクトウィンドウを未保存の編集があるまま閉じると、確認が出る (Save または Accept / Cancel / Don't Save)。

### インスペクタ

Inspect it (⌘I)、`sys inspect: obj`、`obj inspect` で開く。上の表 (Name / Value / Class) は三角で中をたどれる。下の欄は `self` が
見ているオブジェクトの評価欄。いちばん下にエラーの行、**Auto Refresh** のチェックボックス、**Refresh** ボタン (⌘R) がある。

- **表は生きたオブジェクトを追いかける。** Auto Refresh が入っている間 (既定)、約 0.5 秒ごとに、見えている行 (とその親、先頭の `self`) を
  読み直す。値が変わった行だけを書き換え、選択・スクロール・開いた三角はそのまま。行の中身が別のオブジェクトに入れ替わったとき、
  配列や辞書の要素数が変わったときは、その下の行を作り直す (名前が同じ行は開いたまま)。セルを編集している間と、評価の最中
  (デバッガで止まっているときを除く) は読み直さない。チェックを外すと止まり (設定は保存される)、Refresh か ⌘R でその場で読み直す。
- **Value の欄を編集すると、元のオブジェクトが変わる。** 行を選んで Return、または Value をダブルクリックすると入力欄になる。
  打った文字は Smalltalk の式として評価する (`self` はその行の持ち主。例: `NSDate date`、`42`、`'text'`、`nil`、`NSColor redColor`、
  `self minDate`)。**Return で確定、Esc やほかの場所のクリック (入力欄からフォーカスが外れること) は取り消し。** 確定すると値を型と照らし、合えば書き込んで、
  オブジェクトから読み直した値を表示する (セッターが値を丸めたり直したりすれば、その結果が出る)。
- 編集できる行: セッターのあるプロパティ (`readonly` でないもの。セッター経由で書く)、Smalltalk で定義したクラスのスロット、
  可変の配列の要素、可変の辞書の値。編集できない行: 読み取り専用のプロパティ、ObjC のインスタンス変数 (メモリには直接書かない)、
  Swift properties (Mirror) の行、グループの行、先頭の `self`、不変の配列・辞書・集合の要素、`class` や `description` を Smalltalk で
  定義し直したクラスのオブジェクトの行。理由は Value のツールチップに出る。
- **型が合わなければ書かない。** プロパティの宣言の型と比べる: オブジェクトはクラス (`NSDate` のプロパティに文字列は入らない。`nil` は可)、
  数は数 (整数の型は範囲も見る。小数は入らない)、`BOOL` は `true` / `false` だけ、構造体は同じ形の値 (`0@0 extent: 10@20` など)、
  `SEL` はシンボル、`Class` はクラス。合わないときはセッターを呼ばず、いちばん下の行に
  `Type mismatch: dateValue expects NSDate but got 'not a date' (NSString) — not changed` のように出る。スロットと配列・辞書の要素は
  何でも入る (`nil` は配列・辞書では `NSNull` として入る)。
- 式の文法の間違いや評価中のエラー、セッターが投げた例外も、いちばん下の行に出て、オブジェクトは変わらない。この評価では
  デバッガは開かない。
- Value 以外の場所 (または編集できない行) のダブルクリックは、これまでどおりその値の新しいインスペクタを開く。

### デバッガ

Do it などの評価、ボタンのアクションやデリゲートなどのコールバック、プロジェクトの読み込みの中で、`on:do:` で捕まえていない
エラーが起きると、巻き戻す前に止まってデバッガのウィンドウが開く。`halt` と ⌘. (評価中) でも止まる。止まっている間も
ほかのウィンドウ (ワークスペース、エディタ、インスペクタ、作ったアプリ) は使える。

- 上: 命令のボタン。下の表のキーは「Debug」メニューにもある (デバッガのウィンドウが前面のときだけ有効)。
- 左上: フレーム (呼び出しの連鎖。先頭が止まった場所)。選ぶと右上 (ソース。実行中の場所を黄色で示す) と下が変わる。
- 左下: 変数 (self、引数、一時変数、外側のブロックの変数、インスタンス変数)。値の欄を編集すると、その式をフレームの中で評価して代入する。
  ダブルクリックでインスペクタ。
- 右下: 評価欄。選んだフレームの `self` と変数が見える (代入もできる)。ほかの小文字の名前はワークスペース変数。`^` は使えない。

| 命令 | キー | 内容 |
|---|---|---|
| Proceed | ⌘↩ | エラーで止まったとき: エラーとして先へ進める (デバッガが無いときと同じに報告される。ワークスペースはエラー欄と選択、コールバックは Transcript)。`halt`、⌘.、step で止まったとき: そのまま実行を続ける (⌘. でも `Interrupted` にはならない。止めるには Terminate) |
| Restart | ⇧⌘R | 選んだフレームを最初からやり直す。メソッドは引き直すので、止まっている間に直して Accept したメソッドが使われる。⌥ を押しながら (または Restart and Step ⌥⇧⌘R) で、やり直した最初の文で止まる |
| Return… | | 式を尋ね、その値を選んだフレームの答えにして呼び出し側を続ける |
| Terminate | | 評価を終える (`ensure:` は走る。何も報告しない)。ウィンドウを閉じても同じ |
| Into / Over / Out | ⇧⌘I / ⇧⌘J / ⇧⌘U | 1 文ずつ進める (`halt`、⌘.、step で止まったとき。エラーで止まったときは先に Restart する) |
| Open in Editor | | メソッドのフレームなら、プロジェクトのエディタでそのメソッドを開く。直して Accept → Restart が「直して続ける」 |

- 止まっている間にまたエラーになると、2 つ目のウィンドウが開く (入れ子)。古いほうは新しいほうを片づけるまで操作できない。
- Smalltalk ▸ Debug on Error (チェック印) を外すと、エラーでは止まらない (`halt` では止まる)。設定は保存される。
  `--selftest` での起動と環境変数 `STALK_DEBUGGER=0` ではデバッガを付けない (`sys debugOnError: true` で付けられる)。
- モーダルの最中 (アラート、保存パネル)、ビューの描画の最中 (`drawRect:`) などは止まらず、これまでどおりのエラーになり、
  Transcript に `(debugger not opened: 理由)` と 1 行出る。
- ⌘. で止まったときに Proceed すると、評価はそのまま続く (デバッガが無いときのように `Interrupted` にする命令は無い。止めるには Terminate)。
- デバッガが付いている間は、止まっていなくても `on:do:` が少し遅い (約 8%)。付いていなければ影響は無い。

## 9. UI (.stui)

```smalltalk
"Counter.stui は UI ビルダーで作ったファイル。オーナーのスロットにアウトレット、メソッドにアクションがつながる"
NSObject subclass: CounterController [
    | countLabel count |
    incrementButtonClicked: sender [ count := (count ifNil: [0]) + 1. countLabel setStringValue: count printString ]
]
ui := sys loadUI: 'Counter.stui' owner: CounterController new.
ui show.
(ui at: 'countLabel') stringValue.
```

- 相対パスは読み込み中のファイル (`sys currentFile`) のディレクトリ、無ければ作業ディレクトリが基準。
- 読み込みの問題 (未知の部品、オーナーに無いメソッドなど) は警告 (`ui warnings`)。無いメソッドはクリック時に MessageNotUnderstood。
- レイアウトは `frame` (左上原点の絶対座標) に、`anchors` (親の辺に固定) か `pins` (制約: 親や兄弟の辺までの距離、中央寄せ、
  大きさの上下限) を組み合わせる。並べるだけなら StackView。
- TableView のオーナーは `<protocol: NSTableViewDataSource>` を宣言する (メソッドの型が決まる)。ビルダーのハンドラ編集と
  Sync Outlets は、無ければ自動で足す。

## 10. 例

```smalltalk
"NSView サブクラス (Examples/18_DrawDemo)"
NSView subclass: DrawView [
    | dots |
    initWithFrame: frame [ super initWithFrame: frame. dots := NSMutableArray new. ^ self ]
    drawRect: dirtyRect [
        NSColor systemTealColor setFill.
        NSBezierPath fillRect: self bounds.
        NSColor whiteColor setFill.
        dots do: [:p | (NSBezierPath bezierPathWithOvalInRect: ((p x - 6) @ (p y - 6) extent: 12 @ 12)) fill]
    ]
    mouseDown: event [
        dots add: (self convertPoint: event locationInWindow fromView: nil).
        self setNeedsDisplay: true
    ]
]

"テーブルのデータソース (Examples/17_TableDemo)"
NSObject subclass: Rows [
    | rows |
    <protocol: NSTableViewDataSource>
    init [ super init. rows := {'a'. 'b'. 'c'}. ^ self ]
    numberOfRowsInTableView: tv [ ^ rows size ]
    tableView: tv objectValueForTableColumn: col row: i [ ^ rows at: i ]
]
```

その他の例は `Examples/12_Counter` (ウィンドウ・ラベル・ボタンをコードで作り、ボタンのアクションが Smalltalk のメソッド)。

# s-talk

日本語 | [English](README.en.md)

macOS の Objective-C ランタイムを直接使う Smalltalk 処理系です (F-Script の現代版)。Swift で書かれ、値はすべて ObjC オブジェクト、
メッセージは Smalltalk のメソッドにも Cocoa のメソッドにも同じ書き方で届きます。ワークスペース・インスペクタ・クラスブラウザ・デバッガ、
ファイルで書いたクラスが本物の ObjC クラスになるライブ差し替え、Visual Basic 風の UI ビルダーまでを備えています。

```smalltalk
w := NSWindow alloc initWithContentRect: (200@300 extent: 320@120)
    styleMask: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
    backing: NSBackingStoreBuffered defer: false.
w setTitle: 'Hello from s-talk'; makeKeyAndOrderFront: nil.
(1 to: 10) inject: 0 into: [:a :b | a + b].
```

## 必要なもの

- macOS 14 以降 (arm64 で開発・確認。macOS 27.2.1 / Xcode 27.2 / Swift 6.4.2)
- Xcode またはコマンドラインツール (Swift 5.10 以降のツールチェーン、libffi は SDK のもの)
- 初回のビルドで SwiftUIX (https://github.com/SwiftUIX/SwiftUIX) を取得します (ネットワークが必要)

## ビルドと実行

```sh
swift build
swift run STalkApp                      # IDE (ワークスペース)
swift run STalkApp Examples/14_CounterUI   # プロジェクトとして開く (main.st が UI を表示)
swift run stalk                         # CLI の REPL
swift run stalk -e '3 + 4'              # 式を評価
swift run stalk Tests/golden/15-classes.st   # ファイルを実行 (AppKit を使う例は STalkApp で)
swift run stalk pkg add https://github.com/mamipress/stalk-datekit   # パッケージを Packages/ に取り込む (install / update / remove / list / check も)
swift run stalk-test                    # 単体・ゴールデンテスト
swift run STalkApp --selftest all       # GUI の自己テスト (ウィンドウが開き、.bridge/shots/ に PNG を書いて終了)
Packaging/make-ide-app.sh               # IDE をダブルクリックで開けるアプリに (dist/s-talk.app)
Packaging/make-app.sh Examples/20_Memo --name Memo   # s-talk のプロジェクトを単体のアプリに (dist/Memo.app)
open Packaging/Xcode/STalk.xcodeproj    # 同じことを Xcode で (設定は Packaging/Xcode/App.xcconfig)
```

パッケージ (ほかの人が書いたクラスと拡張) は、`stalk.json` に Git の URL + 版の範囲、ZIP、フォルダのどれかで書き、
`stalk pkg` か IDE の File ▸ Packages… でプロジェクトの `Packages/` に取り込みます。パッケージのトップレベルの文は実行されません (`docs/LANGUAGE.md` 6 章、
例は `Examples/27_Packages`)。

アプリ化したものは ad-hoc 署名です (手元の Mac で動きます)。他の人に配るには Developer ID での署名と公証が必要で、
その手順はスクリプトに用意してありますが、まだ実行して確かめていません。

## 5 分間ツアー

1. **ワークスペース**: `swift run STalkApp`。行にカーソルを置いて ⌘P (Print it)、⌘D (Do it)、⌘I (Inspect it)。変数は宣言不要。
   `NSDate date`、`NSWorkspace sharedWorkspace runningApplications` などがそのまま動きます。
2. **インスペクタ**: 何かを ⌘I で開くと、プロパティ・スロット・要素をたどれます。下の欄で `self` に対して評価できます。
3. **クラスファイル**: File ▸ Open Project… (⇧⌘O) で `Examples/12_Counter` を開き、`Counter.st` のメソッドを書き換えて Accept (⌘S)。
   開いているウィンドウのオブジェクトが次の呼び出しから新しい動作になります。
4. **UI ビルダー**: `Examples/14_CounterUI` をプロジェクトとして開き、サイドバーの `Counter.stui` を選択。パレットから部品をダブルクリック
   (またはドラッグ) で追加し、ドラッグで移動、ハンドルで大きさを変え、右のインスペクタでタイトルや色を変えます。⌘Z で取り消し、⌘S で保存。
5. **ハンドラ**: キャンバスのボタンをダブルクリックすると、オーナークラス (`CounterController.st`) にメソッドの雛形が追加され、
   エディタでそのメソッドが選択されます。本体を書いて Accept し、⌘R (テストモード) で本物のウィンドウを開いてボタンを押してみてください。
6. **デバッガ**: ワークスペースで `nil foo` を Do it すると、デバッガが開きます (巻き戻す前に止まります)。フレームと変数を見て、
   下の欄でそのフレームの文脈のまま式を評価できます。メソッドを直して Accept し、Restart でそのフレームからやり直せます。
   `self halt` で止めて Into / Over / Out で 1 文ずつ進めることもできます。切り替えは Smalltalk ▸ Debug on Error。

新しい UI は File ▸ New UI… (⇧⌘N)。Smalltalk からは `sys editUI: 'Panel.stui'` (ビルダー) / `sys loadUI: 'Panel.stui' owner: obj` (実行)。

## 既存の Swift アプリへの組み込み

```swift
import STalkKit

STalk.shared.installMenu()                       // 「s-talk」メニュー (ワークスペース、ブラウザ、Transcript)
STalk.shared.setGlobal("model", value: myModel)  // Smalltalk から model で参照できる
STalk.shared.showWorkspace()
let v = try STalk.shared.evaluate("model name size")
```

`.stui` の UI を使うだけなら STalkUI をリンクして `STUIRuntime.install(STalk.shared.interpreter)` (以後 `sys loadUI:owner:`)、
または Swift から `STUILoader.load(path:owner:interpreter:)`。SwiftUIX の部品も使う場合は STalkSwiftUIX をリンクして
`STalkSwiftUIX.register()`。ビルダーを入れる場合は STalkBuilder をリンクして `STalkBuilder.install()`。
最小の例は `Examples/23_EmbedDemo`。

## ドキュメント

- `docs/LANGUAGE.md` — 言語リファレンス (構文、ObjC との橋渡し、クラス定義、`sys`)
- `Examples/` — 例題 (12_Counter、14_CounterUI、20_Memo、24_Contacts、26_MarkdownReader など)。
  フォルダ名の先頭の数は、入門書「s-talk への招待」の章番号です
- `Tests/README.md` — ゴールデンテストの書式
- `Packaging/Xcode/README.md` — Xcode プロジェクトでアプリを作る手順

入門書「s-talk への招待」は、このリポジトリには含まれていません。

## ライセンス

s-talk は MIT License で公開しています (`LICENSE`)。

UI ビルダーの部品の一部に SwiftUIX (Copyright (c) Vatsal Manot、MIT License) を使っています。
SwiftUIX を含めて配布する場合は、その MIT ライセンスの条文を同梱する必要があります。`Packaging/` のスクリプトで作ったアプリ
(IDE も、プロジェクトから作ったアプリも) には、`Contents/Resources/Licenses/SwiftUIX-LICENSE.txt` として自動で入ります。
SwiftUIX に依存するのは STalkSwiftUIX ターゲットだけで、ほかのターゲットは SwiftUIX 無しで使えます。

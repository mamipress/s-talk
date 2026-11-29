# Xcode プロジェクト (Packaging/Xcode)

日本語 | [English](README.en.md)

`Packaging/make-app.sh` と `make-ide-app.sh` がコマンドで行うことを、Xcode の画面で行うためのプロジェクト。
署名のチームを画面で選び、Product ▸ Archive から配布 (Developer ID 署名、公証) まで進められる。

```sh
open Packaging/Xcode/STalk.xcodeproj
```

## スキーム

| スキーム | ターゲット | できるもの |
|---|---|---|
| App | App | s-talk のプロジェクトから作るアプリ。設定は `App.xcconfig` |
| s-talk | s-talk (+ Runner) | IDE。File ▸ Export as Application… 用のランナーとスクリプトを同梱する |

リポジトリのルートにある Swift パッケージをローカルパッケージとして参照し、ライブラリ (STalkKit、STalkUI、STalkBuilder、STalkSwiftUIX) をリンクする。
アプリ本体のソースは `Sources/STalkApp` (IDE) と `Sources/STalkRunner` (App と Runner) をそのまま参照している (コピーではない)。

## 自分のプロジェクトをアプリにする

`App.xcconfig` を編集して、スキーム App をビルドする。

| 設定 | 意味 |
|---|---|
| `APP_NAME` | アプリの名前 |
| `PRODUCT_BUNDLE_IDENTIFIER` | バンドル ID |
| `STALK_PROJECT` | プロジェクトのフォルダ (相対パスは `Packaging/Xcode` 基準) |
| `STALK_ICON` | アイコン (`.icns` または正方形の `.png`) |
| `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` | バージョン / ビルド番号 |
| `STALK_QUIT_WHEN_LAST_WINDOW_CLOSES` | 最後のウィンドウを閉じたら終了するか (`true` / `false`) |

プロジェクトのフォルダは、ビルドのたびに `Contents/Resources/Project` へコピーされる (ドットファイルと、そのフォルダの `.gitignore` に書かれたものは除く)。
SwiftUIX のライセンス文は `Contents/Resources/Licenses` に入る。

```sh
xcodebuild -project Packaging/Xcode/STalk.xcodeproj -scheme App -configuration Release build
xcodebuild -project Packaging/Xcode/STalk.xcodeproj -scheme App -archivePath /tmp/Memo.xcarchive archive
```

## 署名と配布

- 既定は「Sign to Run Locally」(アドホック署名)。hardened runtime は有効。
- 配るときは、ターゲットの Signing & Capabilities で Team を選び、Product ▸ Archive → Organizer の Distribute App → Direct Distribution。
- エンタイトルメント: App とランナーは空 (`../entitlements.plist`)、IDE は `disable-library-validation` (`../entitlements-ide.plist`)。

## プロジェクトの作り直し

`STalk.xcodeproj` は `generate.py` が書き出す生成物。`Sources/STalkApp` か `Sources/STalkRunner` のファイルを増減したら作り直す。

```sh
python3 Packaging/Xcode/generate.py
```

Xcode の画面で変えたビルド設定は、作り直すと消える。残したい設定は `App.xcconfig` か `generate.py` に書く。

## 確認したこと (2026-11-29)

`xcodebuild` で実行して確かめた:

- スキーム App の Release ビルドと Archive が成功する。できた `Memo.app` は `--selfcheck` が OK、`codesign --verify --deep --strict` が通る
  (アドホック、hardened runtime)。メインスレッドのスタックサイズ (0x20000000) も保たれている。arm64 と x86_64 の両方を含む。
- スキーム s-talk の Release ビルドが成功する。できた `s-talk.app` の中から `--selftest all` が 95/95 (951 checks) で通る
  (`export-app` を含む)。署名は有効で、`disable-library-validation` が付いている。

- 両スキームとも Debug 構成でもビルドできる (当初は Debug でリンクに失敗していた。`ENABLE_DEBUG_DYLIB = NO` を足して修正。
  Xcode の ⌘R / ⌘B は Debug 構成を使う)。Debug でビルドした IDE の中からも `--selftest all` が 95/95 (951 checks) で通る。

確かめていない:

- Xcode の画面での操作 (スキームの選択、⌘B、⌘R、Signing & Capabilities)。
- Team を選んだ署名、Organizer からの配布、公証。開発者アカウントが無いため。
- `STALK_ICON` に PNG を指定した場合 (スクリプト `make-app.sh --icon` では確認済みの同じ処理を使っている)。

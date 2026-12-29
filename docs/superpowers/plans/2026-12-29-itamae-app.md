# いたまえ アプリ本体（第2部）実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `ItamaeCore` を使って、板 → スレ → レスを読み、書き込める Mac アプリ「いたまえ」0.1.0 を作る。

**Architecture:** AppKit。`NSSplitViewController` の3列。状態は `@MainActor @Observable` の `AppModel` 1つに集め、画面は `Observations` で変化を受け取って表示し、操作は `AppModel` のメソッドを呼ぶ。通信・解析・保存はすべて `ItamaeCore` に任せる。

**Tech Stack:** Swift 6.4.4、AppKit、macOS 26、Xcode プロジェクト（フォルダ同期）、Swift Testing、GitHub Actions（`macos-26`）

**Spec:** `docs/specs/SPEC.md`（3・4・8〜14章）。見た目は `docs/mockups/ui-samples.html` のA案、アイコンは `docs/mockups/icon-samples.html` の1番。

## Global Constraints

- 外部ライブラリは使わない。macOS 26 以降。表示は日本語のみ
- アプリの表示名は「いたまえ」、英字は `Itamae`、バンドル ID は `io.github.ninjin0802.itamae`
- 番号を書く場所は `Config/Version.xcconfig` だけ。画面は `Info.plist` から読む
- リキッドグラスは標準部品に任せる。独自の `NSGlassEffectView` は `>>1` のポップアップだけ。レスの本文とスレ一覧には使わない
- 色は `NSColor` の意味のある名前（`labelColor`、`secondaryLabelColor`、`controlAccentColor` など）を使い、ライトとダークを自分で分岐しない
- `⌘` を使う操作はすべてメニューにも置く
- テストは 5ch に接続しない。**どの作業でも 5ch へ投稿しない**
- メモリの上限 300 MB。保存済みの 1000 レスを 0.5 秒以内に表示
- リポジトリにホスト名や個人のパスを書かない

## Review Focus

1. 読み込み中に別のスレを選ぶ → 遅れて届いた前のスレの内容で画面が上書きされない（Task 2）
2. `state.json` が新しい版・壊れている → 起動はでき、理由を知らせ、上書きしない（Task 2）
3. 日本語の変換中に `J` `K` `N` `Space` `Return` を押す → 移動や送信が起きない（Task 5・6）
4. 送信中にウインドウやスレを閉じる → 下書きが残り、二重に送られない（Task 5）
5. 新着の取得で、読んでいた位置が動かない（Task 4）

---

### Task 1: プロジェクトの土台と、更新後もデータが残るかの確認

**Files:** Create `Itamae.xcodeproj/`（`Itamae` と `ItamaeTests` はフォルダ同期、`ItamaeCore` はローカル Package 参照、共有 scheme `Itamae`）、`Config/Version.xcconfig`、`Itamae/App/main.swift`, `App/AppDelegate.swift`, `App/MainWindowController.swift`, `Itamae/Resources/Info.plist`, `Resources/Itamae.entitlements`、`ItamaeTests/BundleTests.swift`、Modify `.github/workflows/ci.yml`

**Interfaces — Produces:** `Config/Version.xcconfig` に `MARKETING_VERSION = 0.1.0`、`CURRENT_PROJECT_VERSION = 1`、`ITAMAE_PRERELEASE =`（Info.plist の `ItamaePrerelease` に渡す）。`enum AppInfo { static var version: String; static var build: String; static var displayVersion: String }`

- [ ] **Step 1:** 空の3列（最小幅 サイドバー 170 / スレ一覧 260 / レス 380、ウインドウ 1140×720、位置と列幅を記憶）が開くアプリを作る。簡易署名（`CODE_SIGN_IDENTITY = -`）、App Sandbox、`com.apple.security.network.client` のみ、Hardened Runtime
- [ ] **Step 2: テスト:** `displayVersion` は試験版の欄が空なら `バージョン 0.1.0（ビルド 1）`、`beta.1` なら `バージョン 0.1.0 beta.1（ビルド 1）`。表示名が `いたまえ`、バンドル ID が上の値
- [ ] **Step 3:** `xcodebuild test -project Itamae.xcodeproj -scheme Itamae -destination 'platform=macOS'` が通る
- [ ] **Step 4: 確認:** Application Support に試しのファイルを書く版を作り、ビルド番号と中身を変えて作り直した版で読めるかを、別のフォルダに置いた2つの `.app` で確かめる。警告が出る・読めない場合は Sandbox を外し、仕様書11章に結果を書く。試しのコードは残さない
- [ ] **Step 5:** CI に `app` ジョブ（`runs-on: macos-26`、上の test コマンド）を足す
- [ ] **Step 6:** `git commit -m "アプリの土台と app の CI を追加"`

### Task 2: AppModel

**Files:** Create `Itamae/App/AppModel.swift`, `Itamae/App/Preferences.swift`、Test `ItamaeTests/AppModelTests.swift`

**Interfaces — Produces:**
- `enum SidebarItem: Hashable { case saved; case board(Board) }`
- `struct OpenThread { let id: ThreadID; let host: String; var title: String; var posts: [Post]; var firstUnread: Int?; var isGone: Bool }`
- `@MainActor @Observable final class AppModel`
  - `init(directory: URL, transport: any HTTPTransport, preferences: Preferences, version: String, now: @escaping () -> Date)`
  - 読み取り専用: `categories: [BoardCategory]`, `favorites: [Board]`, `selection: SidebarItem?`, `threads: [ThreadSummary]`（並べ替えと絞り込み済み）, `thread: OpenThread?`, `isLoading: Bool`, `notice: String?`
  - 変更できる: `filter: String`
  - `func start() async`, `func select(_: SidebarItem) async`, `func open(_: ThreadID, host: String) async`, `func refresh() async`, `func toggleFavorite(_: Board)`, `func markRead(upTo: Int)`, `func unread(_: ThreadSummary) -> Int?`, `func openAdjacent(_ offset: Int) async`, `func draft(for: ThreadID) -> Draft`, `func setDraft(_: Draft, for: ThreadID)`, `func logBytes() -> Int`, `func removeLogs() throws`, `func flush()`
- `@MainActor @Observable final class Preferences`（`UserDefaults` を渡す init、`appearance`, `fontName: String?`, `fontSize: Double`（10〜30、初期 15）, `lineSpacing`（狭い/標準/広い）, `accent: String?`, `compactRows: Bool`, `threadSort: ThreadSort`, `func reset()`）

- [ ] **Step 1: 失敗するテストを書く**（偽の transport、一時フォルダ、固定の時刻）
  - 板一覧・スレ一覧・dat は、保存済みがあれば先に見え、その後で通信の結果に変わる。通信に失敗しても保存済みの内容が残り、`notice` に理由が出る
  - 板一覧とスレ一覧は受け取ったまま `directory/cache/` に保存する
  - A を読み込み中に B を開く → 遅れて届いた A の応答で `thread` が変わらない（A のログは保存される）
  - 10 秒以内の `refresh()` は通信せず、`notice` が `あと N 秒で更新できます`
  - `.gone` → 内容を残して `isGone`、`notice` は `このスレは過去ログになりました`
  - 開いた直後の `firstUnread` は `readUpTo + 1`。全部読んでいれば nil
  - 「保存済み」は開いた日時の新しい順に、ログのあるスレを出す
  - `.newerVersion` → 起動はでき、`notice` に出て、以後 `state.json` を書かない。`.corrupted` → 控えの名前を知らせ、空の状態で続ける
  - `removeLogs()` 後も、お気に入り・既読位置・下書きは残る
  - 状態の保存は変更から 1 秒後にまとめて行い、`flush()` で直ちに書く
  - `Preferences.reset()` で設定だけが初期値に戻る
- [ ] **Step 2:** 失敗 → 実装 → 成功を確かめる。dat の解析は画面を止めないよう `@concurrent` で行う。画面に出していないスレの `posts` は持ち続けない
- [ ] **Step 3:** `git commit -m "画面の状態をまとめる AppModel と設定を追加"`

### Task 3: 板とスレの一覧

**Files:** Create `Itamae/Boards/SidebarViewController.swift`, `Itamae/Threads/ThreadListViewController.swift`, `Threads/ThreadCellView.swift`、Modify `App/MainWindowController.swift`、Test `ItamaeTests/ThreadCellTests.swift`

- [ ] **Step 1:** サイドバーは `NSOutlineView`（source list）。上から「お気に入り」「保存済み」「板一覧」（分類は折りたたみ、開閉を記憶）。空のお気に入りには `板を右クリックして追加できます`。右クリックと `⌘D` で追加・解除
- [ ] **Step 2:** スレ一覧は `NSTableView`。1行目にタイトル（2行まで）と右端の `+3`（0 と未開封は出さない）、2行目に `13レス　勢い 86`（整数に丸める）。詰める設定ではタイトル1行。ツールバーに `NSSearchToolbarItem`（`スレを検索`）と並べ替え（勢い順 / 板の順 / レス数順）
- [ ] **Step 3: テスト:** 行の文字列、VoiceOver の読み上げ `タイトル、13レス、新着3件`、一覧の更新で選択中のスレが保たれる
- [ ] **Step 4:** 通信できない・空・読み込み中の表示を仕様書4章の表のとおりに出す
- [ ] **Step 5:** `git commit -m "板とスレの一覧を追加"`

### Task 4: レスの表示とポップアップ

**Files:** Create `Itamae/Posts/PostsViewController.swift`, `Posts/PostRenderer.swift`, `Posts/PostPopover.swift`、Test `ItamaeTests/PostRendererTests.swift`

**Interfaces — Produces:** `struct RenderedThread { let text: NSAttributedString; let ranges: [Int: NSRange] }`、`PostRenderer.render(_ posts: [Post], style: PostStyle) -> RenderedThread`、`PostsViewController.selectedPost: Int?`, `func select(post: Int)`, `func showReferences()`, `func jumpToFirstUnread()`

- [ ] **Step 1: 試作:** `NSTextView`（TextKit 2）に作り物の 1000 レス（平均 120 字、改行 3）を出し、解析から最初の表示までを Release ビルドで5回測る。中央値が 0.5 秒を超え、直しても届かなければ仕様書6章のとおり `NSTableView` に変える。結果を仕様書9章に書く
- [ ] **Step 2: テスト:** 見出し行 `1　名無しさん　2026/…　ID:xxxx` は小さく薄く、本文は設定の字体と行間。`.anchor`・`.link`・`.thread` に専用の属性が付き、`ranges` が各レスを指す。本文の文字列をコピーすると見たままの文字になる
- [ ] **Step 3:** 本文の最大幅は 640 pt。`>>1` に重ねるか、選んで `Return` でポップアップ（`NSGlassEffectView`、`Esc` で閉じる、最大 5 レス、それ以上は `ほか N 件`）。存在しない番号では何も出さない。`>>1` を押すとそのレスへ動く
- [ ] **Step 4:** URL は既定のブラウザで開く。5ch のスレはアプリ内で開く
- [ ] **Step 5:** 画面に見えた最大の番号を `markRead` に渡す（スクロールが止まってから 0.3 秒後）。更新で増えたレスは末尾に足し、読んでいた位置を動かさない。新着の境目に `ここから新着` の線
- [ ] **Step 6:** VoiceOver でレスごとに番号と本文を読める
- [ ] **Step 7:** `git commit -m "レスの表示とポップアップを追加"`

### Task 5: 書き込み

**Files:** Create `Itamae/Compose/ComposeViewController.swift`, `Compose/ConfirmSheet.swift`、Modify `App/AppModel.swift`、Test `ItamaeTests/ComposeTests.swift`

**Interfaces — Produces:** `AppModel.posting: PostingState`（`enum PostingState { case idle; case sending; case confirm(message: String, form: PostForm); case failed(String); case unknown }`）、`func submitDraft() async`, `func confirmPost() async`, `func cancelPost()`

- [ ] **Step 1: 失敗するテストを書く:** 成功で下書きが消えてスレを更新する（10 秒の制限を待ってから）。確認・失敗・不明では下書きが残る。`sending` の間の `submitDraft()` は何もしない。`confirmPost()` は `confirm` のときだけ送る。途中でスレを変えても、送信したスレの下書きと結果だけが変わる。本文が空白だけなら送らない
- [ ] **Step 2:** レスの列の下に書き込み欄（名前、メール、本文、`送信`）。`⌘N` で開き、`Esc` で閉じても下書きは残る。`⌘Return` で送信。変換中の `Return` では送らない
- [ ] **Step 3:** 確認画面はシートで全文を見せ、`同意して書き込む` / `やめる`（初期の選択は `やめる`）。不明のときは `書き込めたか分かりません。スレを更新して確かめてください。`
- [ ] **Step 4:** （転送時の本文漏れは Core 側で対応済み）Cookie は `HTTPCookieStorage.shared` に置く（Sandbox の中なのでこのアプリ専用。通信先と転送先を 5ch.io と bbspink.com に限っているので、ほかの Cookie は入らない）
- [ ] **Step 5:** `git commit -m "書き込み欄と確認画面を追加"`

### Task 6: メニューとショートカット

**Files:** Create `Itamae/App/MainMenu.swift`、Modify 各 ViewController、Test `ItamaeTests/ShortcutTests.swift`

- [ ] **Step 1: テスト:** 仕様書4章の一覧のうち 0.1 の分がすべてメニューにある。同じ組み合わせが2つない。入力欄に焦点がある間と変換中は `J` `K` `N` `Space` を処理しない
- [ ] **Step 2:** 仕様書4章の一覧のとおりに実装する。選べない操作はメニューで灰色になる。`J` などの単独のキーは「移動」メニューに説明として載せる
- [ ] **Step 3:** キーボードだけで、起動 → 板 → スレ → 最後のレス → 書き込み欄 → 閉じる、ができることを実機で確かめる
- [ ] **Step 4:** `git commit -m "メニューとショートカットを追加"`

### Task 7: 設定・クレジット・アイコン

**Files:** Create `Itamae/Settings/SettingsWindowController.swift`, `Itamae/Credits/CreditsWindowController.swift`, `Itamae/Resources/AppIcon.icon/`、Test `ItamaeTests/SettingsTests.swift`

- [ ] **Step 1: テスト:** 仕様書4章の設定（0.1 の分）を変えると `Preferences` に入り、開き直しても残る。クレジットの文字列が `AppInfo.displayVersion` と一致し、`MIT License`、`Copyright (c) 2026 ninjin`、`5ちゃんねる公式のアプリではありません` を含む
- [ ] **Step 2:** 設定は「表示」「一覧」「データ」の3タブ。変更は開いている画面にすぐ反映。ログの削除は、サイズと `過去ログになったスレは取り直せません` を示して確認を取る。「初期設定に戻す」と「書き込み用の Cookie を削除」を置く
- [ ] **Step 3:** クレジットは「いたまえについて」から開く。リポジトリの URL は `https://github.com/ninjin0802/Itamae`、報告先は `/issues`
- [ ] **Step 4:** アイコンは見本1番の図形を、背景・棒・布・文字の層に分けた SVG で作り、Icon Composer 形式にする。16px まで見て確かめる
- [ ] **Step 5:** `git commit -m "設定・クレジット・アイコンを追加"`

### Task 8: 配布の準備と測定

**Files:** Create `scripts/release.sh`, `README.md`, `CHANGELOG.md`

- [ ] **Step 1:** `scripts/release.sh`: 作業ツリーに変更があれば止まる。`HEAD` のタグが `v<版>`（試験版は `v<版>-<試験版>`）と一致しなければ止まる。Release ビルド → `codesign --verify --strict` → `hdiutil` で `Itamae-<版>.dmg`（Applications へのリンク付き）→ SHA-256 を表示。アップロードはしない
- [ ] **Step 2: 確認:** タグなし、違うタグ、変更ありの3つで止まり、正しいタグで dmg ができる（試しのタグは消す）
- [ ] **Step 3:** README に入れ方（仕様書11章の手順）、できること、ビルド方法、ライセンス。CHANGELOG に「未リリース」
- [ ] **Step 4:** 仕様書9章の3つの場面でメモリを測り、結果を仕様書に書く。300 MB を超えたら直す
- [ ] **Step 5:** 仕様書14章の公開条件を1つずつ確かめ、済んだものに印を付ける。利用者にしか確かめられないもの（実際の投稿、別の Mac、利用条件）は残す
- [ ] **Step 6:** `git commit -m "配布用スクリプトと README を追加"`

# ItamaeCore（第1部）実装計画

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 5ch の取得・解析・保存・書き込みを受け持つ `ItamaeCore` と、それを守る CI を作る。

**Architecture:** AppKit に依存しない Swift Package。通信は `HTTPTransport` の後ろに置き、テストは偽物を差し込んで 5ch に接続せずに行う。画面（第2部）はこの Package の公開 API だけを使う。

**Tech Stack:** Swift 6.4.4（Swift 6 言語モード）、Foundation、Swift Testing、Docker（`swift:6.4.4`）、GitHub Actions

**Spec:** `docs/specs/SPEC.md`（3・5・7・8・10・13・14章）

## Global Constraints

- 外部ライブラリは使わない。AppKit を import しない。Linux と macOS 26 の両方でビルドできること（Linux では `#if canImport(FoundationNetworking)` で import）。
- コメント・コミットメッセージ・エラー文は日本語。
- テストは 5ch に接続しない。`Fixtures` とテスト内のデータはすべて作り物にする。
- 名乗りは `Monazilla/1.00 (Itamae/<版>)`。ブラウザのふりをしない。
- リポジトリにホスト名や個人のパスを書かない。
- `ItamaeCore` の公開型はすべて `Sendable`。
- テストの実行: `ITAMAE_HOST` を設定して `scripts/core-test.sh`。

## Review Focus

1. dat の途中に壊れた行や空の行がある → その行も1レスとして数え、以後のレス番号がずれない（Task 2）
2. `>>99999999999999999999` や `>>5-1` → 落ちずに、前者は文字、後者は何もしない文字として扱う（Task 3）
3. スレ内のリンクから作った板名・番号に `../` が混じる → 保存先の外に書かない（Task 5）
4. 送信後に応答が途切れる → 失敗と言い切らず「不明」とし、再送しない（Task 7）
5. 続きの取得に対し、サーバーが `Range` を無視して 200 で全体を返す → 二重につなげず置き換える（Task 4）

---

### Task 1: Package、文字コード、CI

**Files:**
- Create: `ItamaeCore/Package.swift`, `ItamaeCore/Sources/ItamaeCore/Parsing/CP932.swift`, `scripts/core-test.sh`, `.github/workflows/ci.yml`, `.gitignore`, `LICENSE`
- Test: `ItamaeCore/Tests/ItamaeCoreTests/CP932Tests.swift`

**Interfaces — Produces:**
- `public enum CP932 { static func decode(_ data: Data) -> String; static func encode(_ string: String) -> Data }`

- [ ] **Step 1:** `Package.swift`（tools 6.2、platforms `.macOS(.v26)`、library `ItamaeCore`、testTarget）、MIT の `LICENSE`（`Copyright (c) 2026 ninjin`）、`.gitignore`（`.build/`, `DerivedData/`, `xcuserdata/`, `.DS_Store`, `.superpowers/`, `*.dmg`）を作る
- [ ] **Step 2:** `scripts/core-test.sh`: `set -euo pipefail`。`ITAMAE_HOST` が空なら使い方を出して終了コード 2。`rsync -a --delete --exclude .build ItamaeCore/` を `$ITAMAE_HOST:work/Itamae/ItamaeCore/` へ、`compose.yaml` を `work/Itamae/` へ送り、`ssh` で `docker compose run --rm dev swift test --package-path ItamaeCore "$@"` を実行する。リポジトリのどこから呼んでも動くこと
- [ ] **Step 3: 失敗するテストを書く**

```swift
@Test func 機種依存文字を読める() { #expect(CP932.decode(Data([0x87,0x40,0xFB,0xFC,0x81,0x60,0x82,0xA0])) == "①髙～あ") }
@Test func 壊れたバイトだけ置き換える() { #expect(CP932.decode(Data([0x82,0xA0,0x81,0xFF,0x82,0xA2])) == "あ\u{FFFD}い") }
@Test func 末尾で切れた2バイト文字() { #expect(CP932.decode(Data([0x41,0x82])) == "A\u{FFFD}") }
@Test func 半角カナ() { #expect(CP932.decode(Data([0xB1,0xB2])) == "ｱｲ") }
@Test func 往復できる() { #expect(CP932.decode(CP932.encode("名無しさん①～")) == "名無しさん①～") }
@Test func ない文字は文字参照にする() { #expect(CP932.encode("a😀b") == Data("a&#128512;b".utf8)) }
```

- [ ] **Step 4:** `scripts/core-test.sh` を実行し、`CP932` が無いという理由で失敗することを確かめる
- [ ] **Step 5:** 実装する。`String.Encoding(rawValue: 0x80000420)`（windows-31j）で全体を変換し、nil のときだけ1文字ずつ変換する。先頭バイトは 0x81–0x9F と 0xE0–0xFC。続くバイトが 0x40–0x7E, 0x80–0xFC でなければ先頭バイトだけを U+FFFD にし、続くバイトが ASCII なら次の文字として読む。範囲内で変換できない組と、0xFD–0xFF が続く組は2バイトまとめて U+FFFD にする。`encode` は `Character` ではなく `UnicodeScalar` ごとに試し、変換できないものを `&#<10進>;` にする
- [ ] **Step 6:** テストが全部通ることを確かめる
- [ ] **Step 7:** `.github/workflows/ci.yml`: `pull_request` と `main` への `push` で動く。`permissions: contents: read`。ジョブ `core` は `ubuntu-latest` + `container: swift:6.4.4` で `swift test --package-path ItamaeCore`。`actions/checkout` はコミット SHA で固定し、版をコメントに書く。`app` ジョブは第2部で足す
- [ ] **Step 8:** `git commit -m "ItamaeCore の土台と CI を追加"`

### Task 2: 板一覧・スレ一覧・dat の解析

**Files:**
- Create: `ItamaeCore/Sources/ItamaeCore/Models/Board.swift`, `Models/Thread.swift`, `Models/Post.swift`, `Parsing/BoardMenuParser.swift`, `Parsing/SubjectParser.swift`, `Parsing/DatParser.swift`, `Parsing/HTMLText.swift`
- Test: `BoardMenuParserTests.swift`, `SubjectParserTests.swift`, `DatParserTests.swift`

**Interfaces:**
- Consumes: `CP932.decode`
- Produces:
  - `struct Board: Codable, Hashable, Sendable { let name, host, directory: String }`
  - `struct BoardCategory: Codable, Hashable, Sendable { let name: String; let boards: [Board] }`
  - `struct ThreadID: Codable, Hashable, Sendable { let board, key: String; init?(board: String, key: String); var createdAt: Date }` — `board` は `[A-Za-z0-9_-]+`、`key` は数字 9〜10 桁だけを受け付ける
  - `struct ThreadSummary: Hashable, Sendable { let id: ThreadID; let title: String; let count: Int; func momentum(now: Date) -> Double }`
  - `struct Post: Hashable, Sendable { let number: Int; let name, mail, date: String; let id: String?; let rawBody: String }`
  - `struct ThreadLog: Sendable { let title: String; let posts: [Post] }`
  - `BoardMenuParser.parse(_ data: Data) throws -> [BoardCategory]`
  - `SubjectParser.parse(_ data: Data, board: String) -> [ThreadSummary]`
  - `DatParser.parse(_ data: Data) -> ThreadLog`
  - `HTMLText.unescape(_ s: String) -> String`（`&amp; &lt; &gt; &quot; &nbsp; &#N; &#xN;`。不正な番号は元のまま）、`HTMLText.plain(_ html: String) -> String`（`<br>` を改行にし、他のタグを捨ててから unescape）

- [ ] **Step 1: 失敗するテストを書く**
  - 板一覧: `menu_list[].category_content[]` の `board_name`, `url` を使う。ホストが `.5ch.io` で終わり、パスがちょうど1階層の板だけを残す。`bbspink.com`、`5ch.works`、`evil5ch.io`、`menu.5ch.io/x/y/` は落ちる。板が 0 件の分類は出さない。`category_name` は分類に無ければ最初の板のものを使う。JSON でなければ throw
  - スレ一覧: `1797332266.dat<>【超解像】作り物 (1)  (533)` → title `【超解像】作り物 (1)`、count 533。タイトル中の `&amp;` を戻す。形の違う行は飛ばす
  - 勢い: 立ってから 2 日で 100 レス → 50。立ってから 1 分未満でも無限大や負にならない（経過の下限は 60 秒）
  - dat: `名無し<>sage<>2026/01/17(土) 01:22:47.95 ID:AbCd0<> 本文 <>題名` → number 1、date `2026/01/17(土) 01:22:47.95`、id `AbCd0`、title `題名`。ID なしは nil。名前の `</b>◆trip<b>` はタグを除く
  - 項目が足りない行と空行も1レスと数え、rawBody は読めた文字のまま、続くレスの番号が正しい。末尾の改行では数えない
- [ ] **Step 2:** 失敗を確かめる
- [ ] **Step 3:** 実装する。dat は `0x0A` で行に分けてから変換する（CP932 の2バイト目に 0x0A は現れない）
- [ ] **Step 4:** 通ることを確かめる
- [ ] **Step 5:** `git commit -m "板一覧・スレ一覧・dat の解析を追加"`

### Task 3: 本文の解釈

**Files:** Create `Parsing/PostBody.swift`、Test `PostBodyTests.swift`

**Interfaces:**
- Consumes: `HTMLText`, `ThreadID`
- Produces:
  - `struct ThreadLink: Hashable, Sendable { let host: String; let id: ThreadID }`
  - `enum PostSegment: Hashable, Sendable { case text(String); case anchor(ClosedRange<Int>, label: String); case link(URL, label: String); case thread(ThreadLink, label: String) }`
  - `PostBody.parse(_ rawBody: String) -> [PostSegment]`（隣り合う `.text` はまとめる）
  - `PostBody.plainText(_ rawBody: String) -> String`

- [ ] **Step 1: 失敗するテストを書く**
  - `<a href="../test/read.cgi/software/1/1">&gt;&gt;1</a> <br> 乙` → `[.anchor(1...1, label: ">>1"), .text(" \n 乙")]`。行頭と行末にある dat 由来の空白1つは、本文全体の先頭と末尾だけ除く
  - `>>3-5` → `3...5`。`>>5-3`、`>>0`、桁あふれ → `.text`
  - `https://example.com/a?b=1&amp;c=2` → URL は `&` に戻る。`ttps://example.com` → `https://example.com`、`ttp://` → `http://`（表示はそのまま）
  - 後ろの `。`、`、`、`)`、`」` は URL に含めない（`(` が URL 内にあれば対になる `)` は含める）
  - `https://egg.5ch.io/test/read.cgi/software/1768580567/l50` と `5ch.net` の同じ形 → `.thread`（host は `.5ch.io` に直す）。`https://evil5ch.io/test/...` は `.link`
  - `<script>alert(1)</script>` → タグを除いた `.text("alert(1)")`。`javascript:alert(1)` は `.text`
- [ ] **Step 2:** 失敗を確かめる → **Step 3:** 実装する（`NSRegularExpression` ではなく Swift の `Regex`）→ **Step 4:** 通ることを確かめる
- [ ] **Step 5:** `git commit -m "本文のアンカーとリンクの解釈を追加"`

### Task 4: 取得と続きの取得

**Files:** Create `Network/HTTPTransport.swift`, `Network/FiveChClient.swift`, `Network/RefreshGate.swift`、Test `FiveChClientTests.swift`, `RefreshGateTests.swift`

**Interfaces:**
- Consumes: Task 2 の型と解析
- Produces:
  - `protocol HTTPTransport: Sendable { func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) }`、`struct URLSessionTransport: HTTPTransport`（時間切れ 20 秒、`init(session: URLSession)`）
  - `struct CachedDat: Hashable, Sendable { let data: Data; let lastModified: String? }`
  - `enum DatResult: Hashable, Sendable { case unchanged; case updated(CachedDat); case gone }`
  - `enum FetchError: Error, Hashable { case http(Int); case tooLarge }`
  - `struct FiveChClient: Sendable { init(transport: any HTTPTransport, version: String); func boardMenu() async throws -> Data; func subjects(of: Board) async throws -> Data; func dat(host: String, id: ThreadID, cached: CachedDat?) async throws -> DatResult }`
  - `actor RefreshGate { func waitTime(for: ThreadID, now: Date) -> TimeInterval; func recordSuccess(_: ThreadID, now: Date); func recordFailure(_: ThreadID, now: Date) }`

- [ ] **Step 1: 失敗するテストを書く**（偽の transport が受け取った要求を記録する）
  - すべての要求の `User-Agent` が `Monazilla/1.00 (Itamae/0.1.0)`、URL が https
  - 保存済み N バイト → `Range: bytes=<N-1>-`、`If-Modified-Since`、`Accept-Encoding: identity` が付く。初回は `Range` が付かない
  - 206 で `\n` 始まり → 2バイト目以降をつなげた `.updated`。`\n` だけ → `.unchanged`
  - 206 で `\n` 以外の始まり、または 416 → `Range` と `If-Modified-Since` なしで1回だけ取り直す
  - 200 → 置き換え。304 → `.unchanged`。404 と 410 → `.gone`。503 → `.http(503)` を throw
  - 応答が 16 MB を超えたら `.tooLarge`
  - dat の応答の `url` のパスが要求と違う（転送された） → `.gone`。板一覧とスレ一覧で同じことが起きたら `.http(<状態番号>)` を throw
  - 要求の `cachePolicy` は `.reloadIgnoringLocalCacheData`（304 と 206 を自分で扱うため）
  - 名乗りは `enum UserAgent { static func string(version: String) -> String }`（internal）にまとめ、Task 7 でも使う
  - RefreshGate: 成功後 10 秒、失敗のたびに 10→20→40 秒、上限 300 秒。成功で 10 秒に戻る
- [ ] **Step 2:** 失敗を確かめる → **Step 3:** 実装する → **Step 4:** 通ることを確かめる
- [ ] **Step 5:** `git commit -m "5ch からの取得と続きの取得を追加"`

### Task 5: 保存

**Files:** Create `Storage/AppState.swift`, `Storage/StateStore.swift`, `Storage/LogStore.swift`、Test `StateStoreTests.swift`, `LogStoreTests.swift`

**Interfaces:**
- Produces:
  - `struct Draft: Codable, Hashable, Sendable { var name, mail, message: String }`
  - `struct ThreadRecord: Codable, Hashable, Sendable { var title: String; var host: String; var lastModified: String?; var count: Int; var readUpTo: Int; var openedAt: Date }`
  - `struct AppState: Codable, Hashable, Sendable { static let currentVersion = 1; var schemaVersion: Int; var favorites: [Board]; var threads: [String: ThreadRecord]; var drafts: [String: Draft] }`（キーは `ThreadID.storageKey` = `board/key`）
  - `mutating func markRead(_ id: ThreadID, upTo: Int)`（減らさない、`count` を超えない）、`func unread(_ summary: ThreadSummary) -> Int?`（未開封は nil、負にしない）
  - `struct StateStore: Sendable { init(directory: URL); func load() throws -> AppState; func save(_: AppState) throws }`、`enum StateError: Error { case newerVersion(Int); case corrupted(backup: URL) }`
  - `struct LogStore: Sendable { init(directory: URL); func data(for: ThreadID) throws -> Data?; func save(_: Data, for: ThreadID) throws; func totalBytes() throws -> Int; func removeAll() throws }`

- [ ] **Step 1: 失敗するテストを書く**（一時フォルダを使う）
  - 保存して読み直すと等しい。ファイルがなければ空の状態
  - `schemaVersion: 2` → `.newerVersion(2)` を throw し、ファイルの中身は変わらない
  - 壊れた JSON → 控え `state.corrupted-*.json` に移し、`.corrupted` を throw。控えの中身は元と同じ
  - `ThreadID(board: "../x", key: "1768580567")`、`key: "1/2"` は nil
  - 復号した `Board` の host が `.5ch.io` で終わらない、または directory が不正なら、壊れた状態として扱う
  - ログの保存、合計、全削除。全削除で `state.json` は残る
  - `markRead` と `unread` の上の決まり
- [ ] **Step 2:** 失敗を確かめる → **Step 3:** 実装する（書き込みは `Data.write(options: .atomic)`）→ **Step 4:** 通ることを確かめる
- [ ] **Step 5:** `git commit -m "ログと状態の保存を追加"`

### Task 6: 並べ替えと絞り込み

**Files:** Create `Models/ThreadList.swift`、Test `ThreadListTests.swift`

**Interfaces — Produces:**
- `enum ThreadSort: String, CaseIterable, Codable, Sendable { case momentum, number, count }`
- `ThreadList.arrange(_ threads: [ThreadSummary], sort: ThreadSort, filter: String, now: Date) -> [ThreadSummary]`

- [ ] **Step 1: 失敗するテストを書く:** `momentum` と `count` は多い順、`number` は受け取った順。同じ値なら受け取った順を保つ。絞り込みは前後の空白を無視し、大文字小文字・全角半角を区別しない（`ＭＡＣ` で `mac` が見つかる）。空なら全件
- [ ] **Step 2:** 失敗を確かめる → **Step 3:** 実装する → **Step 4:** 通ることを確かめる
- [ ] **Step 5:** `git commit -m "スレ一覧の並べ替えと絞り込みを追加"`

### Task 7: 書き込み

**Files:** Create `Posting/PostForm.swift`, `Posting/PostResponse.swift`, `Posting/Poster.swift`、Test `PostFormTests.swift`, `PostResponseTests.swift`, `PosterTests.swift`

**Interfaces:**
- Consumes: `HTTPTransport`, `CP932`, `HTMLText.plain`, `Draft`, `ThreadID`
- Produces:
  - `struct PostForm: Hashable, Sendable { let action: URL; let fields: [Field] }`（`struct Field: Hashable, Sendable { let name, value: String }`、並び順を保つ）、`PostForm.parse(_ data: Data, pageURL: URL) -> PostForm?`、`func encoded() -> Data`
  - `enum PostOutcome: Hashable, Sendable { case success; case confirm(message: String, form: PostForm); case failure(message: String); case unknown }`
  - `PostResponse.parse(_ data: Data, status: Int, pageURL: URL) -> PostOutcome`
  - `struct Poster: Sendable { init(transport: any HTTPTransport, version: String); func submit(_ draft: Draft, host: String, id: ThreadID) async throws -> PostOutcome; func confirm(_ form: PostForm) async -> PostOutcome }`

- [ ] **Step 1: 失敗するテストを書く**
  - `action` に `bbs.cgi` を含むフォームだけを選ぶ（同じページに UPLIFT のログインフォームがあっても選ばない）。`//egg.5ch.io/test/bbs.cgi` を https に直す。送信先のホストが `.5ch.io` で終わらない、または https でなければ nil
  - 送る項目は `bbs`, `key`, `time`, `FROM`, `mail`, `MESSAGE`, `submit=書き込む` と、フォームの他の hidden。値は CP932 にしてから `application/x-www-form-urlencoded`。空白は `+`、改行は `%0D%0A`、`あ` は `%82%A0`、`😀` は `%26%23128512%3B`
  - 応答の判定: タイトルに `書きこみました` か `2ch_X:true` → success。`書き込み確認` か `2ch_X:cookie` → confirm（文面と、同意して送り直すフォーム）。`ＥＲＲＯＲ` か `2ch_X:error` か 4xx → failure（タグを除いた文）。どれでもない、5xx、空 → unknown。確認画面なのにフォームが読めない → failure
  - 本文に「書きこみました」を含むエラーページを success にしない（判定はタイトルと `2ch_X` だけで行う）
  - `submit`: フォーム取得で失敗 → throw（まだ送っていない）。送信中の時間切れや切断 → `.unknown`。**どの場合も送信は1回だけ**（記録した POST の数が 1）
  - `confirm` は渡されたフォームを1回だけ送る。自動で `confirm` を呼ぶ経路がない（確認画面が返ったときの POST の数が 1）
  - POST に `Referer`（スレの URL）と `User-Agent` が付く
- [ ] **Step 2:** 失敗を確かめる → **Step 3:** 実装する → **Step 4:** 通ることを確かめる
- [ ] **Step 5:** `git commit -m "書き込みの送信と応答の判定を追加"`

応答の目印（`書きこみました`、`2ch_X`）は昔からの形にもとづく。今も同じかは、利用者が確認した実際の投稿で確かめる。

---

## 第2部（この計画の後に書く）

画面、メニューとショートカット、設定、クレジット、アイコン、`app` の CI、`release.sh`。第1部の公開 API が固まってから、別の計画にする。

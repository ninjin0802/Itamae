<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="いたまえのアイコン。青いのれんに白い字で &gt;&gt;1">

# いたまえ

Mac で 5ch を、軽く、美しく読む。

macOS 26 以降・Apple シリコン ｜ [MIT License](LICENSE)

**5ちゃんねる公式のアプリではありません。** 個人が開発している非公式のアプリです。

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="いたまえの画面。左に板一覧、中央にスレ一覧、右にレスがカードで並んでいる">
</picture>

<p align="center"><sub>画面の板、スレ、書き込み、画像は、すべて撮影用に作った見本です。</sub></p>

5ch（旧 2ch）と BBSPINK を読み書きする、macOS 用の専用ブラウザです。BBSPINK には成人向けの板があります。表示は日本語だけです。

## ダウンロード

**[配布ページから最新版をダウンロード](https://github.com/ninjin0802/Itamae/releases/latest)**

「Assets」にある `Itamae-0.2.0.dmg` を選びます（番号は版ごとに変わります）。macOS 26 以降の、Apple シリコンの Mac で動きます。

## 特長

### 軽い

作り物の 1000 レスのスレを開いて測ると、メモリは 121MB でした。上限の目標は 300MB です。

<sub>2026-12-30 の実測。作り物の 1000 レスのスレ 1 つ、Apple M5、macOS 27.3.1、リリース用ビルド、裏に開いたウインドウで <code>footprint</code> の 3 回の中央値。前に見えているウインドウでは増える可能性があります。使い方によっても増えます。</sub>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-lightweight-dark.png">
  <img src="docs/images/feature-lightweight.png" width="640" alt="1000 レスあるスレの、996 番から 1000 番までを表示した画面">
</picture>

### 返信をツリーで追える

番号順とツリー表示を切り替えられます。返信は、返信先のすぐ下に並びます。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-tree-dark.png">
  <img src="docs/images/feature-tree.png" width="640" alt="ツリー表示。2 番への返信 3 番、その返信 5 番、さらに 9 番が段になって並んでいる">
</picture>

### 画像と動画を、その場で

画像と動画をレスの中に表示します。どれを自動で表示するかは、設定で選べます。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-media-dark.png">
  <img src="docs/images/feature-media.png" width="640" alt="本文のリンクの下に、カレーの絵が表示されたレス">
</picture>

### 検索と NG

スレの中の言葉を探せます。全板のスレタイ検索もあります（外部の検索サイト ff5ch.syoboi.jp を使います）。見たくないレスは、ID、名前、語句で NG にできます。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/feature-search-dark.png">
  <img src="docs/images/feature-search.png" width="640" alt="スレ内の検索で「味噌汁」に色が付き、NG にしたレスが 1 行にたたまれた画面">
</picture>

<details>
<summary>ほかの機能</summary>

- 板一覧、スレ一覧、レスを3列で読む
- 板一覧を隠して 2 列にする（ツールバーのボタンか `⌃⌘S`）
- スレ一覧の位置を、レスの左・上・右・下から選ぶ
- 板の名前か英字名で、板一覧を絞り込む
- `>>1` に重ねると元のレスが出て、押すとそのレスへ移る
- お気に入りの板、既読位置、新着数
- 読んだスレを保存し、後から読み直す（過去ログになったスレも読める）
- スレを勢い順・板の順・レス数順に並べ替え（昇順と降順）、スレ名で絞り込む
- 開いているスレと、選んでいる板のスレ一覧の自動更新（初めからオン。スレの間隔は設定で 1〜10 秒）。自動スクロール（初めはオフ）
- スレへの書き込みと、スレ立て。自分が書いたレスには印が付く
- レスへの返信（`>>番号` を入れて書き込み欄を開く。右クリックからは引用もできる）
- タブで複数のスレを開いておく
- 自分への返信の通知
- 過去ログになったスレの印
- アスキーアートを、専用のフォントで崩れにくく表示する
- ライトとダーク、フォント、文字の大きさ、行間、強調の色などの設定

</details>

## 入れ方

次の手順で入れます。

1. dmg を開き、`Itamae.app`（いたまえ）を `Applications` へドラッグする
2. アプリを開く

このアプリは Apple の公証を受けていないため、ダウンロードしたものは最初の起動が止められます。その場合は次の手順で開きます。

1. アプリを開き、警告を閉じる
2. 「システム設定」→「プライバシーとセキュリティ」を開く
3. いたまえの「このまま開く」を押す

Control キーを押しながら開く方法では回避できません（macOS 15 以降）。詳しくは [Apple の案内](https://support.apple.com/en-au/102445)を見てください。

## 新しい版への更新

0.3.0 からは、アプリの中で更新できます。1日に1回だけ新しい版を確かめ、見つかると変更点を見せます。入れ替えるかは、そのときに選べます。勝手には入れ替えません。

- 自分で確かめるには、メニューの「新しい版を確かめる…」を選びます。
- 自動で確かめるのは、設定の「通知」の「新しい版を自動で確かめる」でオフにできます。
- 確かめるときは GitHub に接続します。GitHub には IP アドレスと、アプリ名と版が伝わります。使っている人や Mac の情報は送りません。
- **0.2.0 以前を使っている場合は、一度だけ手で入れ替えてください**（上の「入れ方」と同じ手順です）。

## ショートカットキー

| キー | 動き |
|---|---|
| `Space` / `⇧Space` | 1画面進む / 戻る |
| `J` / `K` | 次 / 前のレスを選ぶ |
| `R` | 選んだレスに返信する |
| `⌘F` | スレ内を検索する |
| `⌘T` / `⌘W` | 新しいタブを開く / タブを閉じる |
| `⌘R` | 更新する |

<details>
<summary>すべてのショートカットキー</summary>

| キー | 動き |
|---|---|
| `⌘1` / `⌘2` / `⌘3` | 板一覧 / スレ一覧 / レスへ移る |
| `⌃⌘S` | 板一覧を隠す / 表示する |
| `⌘[` / `⌘]` | 前に開いたスレへ戻る / 進む |
| `Space` / `⇧Space` | 1画面進む / 戻る |
| `J` / `K` | 次 / 前のレスを選ぶ |
| `N` | 最初の新着レスへ飛ぶ |
| `R` | 選んだレスに返信する |
| `⌘↑` / `⌘↓` | 先頭 / 末尾へ飛ぶ |
| `Return` / `Esc` | 選んだレスの `>>1` を出す / 閉じる |
| `⌥⌘B` | 板を検索する |
| `⌘F` / `⌘G` / `⇧⌘G` | スレ内を検索 / 次 / 前の一致へ移る |
| `⇧⌘F` | 全板のスレタイを検索する |
| `⌘T` / `⌘W` | 新しいタブを開く / タブを閉じる |
| `⌃Tab` / `⌃⇧Tab` | 次 / 前のタブへ移る |
| `⌘R` | 更新する |
| `⌘N` / `⌘Return` | 書き込み欄を開く / 送信する |

ほかのキーは、メニューの項目の横に表示しています。

多くのキーは、設定の「キー」で変えられます。

</details>

## 使う前に知っておくこと

- **書き込みとスレ立ては公開の掲示板に残り、取り消せません。** 送る前に内容と宛先を確かめてください。
- 「書き込めたか分かりません」と出たときは、もう一度送る前にスレを確かめてください。二重投稿を防ぐため、アプリは自動で送り直しません。
- **画像を読み込むと、画像を置いたサーバーにあなたの IP アドレスが伝わります。** 初めは、よく使われる置き場所の画像だけを自動で表示し、ほかは押すと表示します。設定で変えられます。
- 全板のスレタイ検索では、入力した言葉と IP アドレスが検索サイトに伝わります。
- **読んだスレのログは、消すと元に戻せません。** 過去ログになったスレは取り直せません。

<details>
<summary>細かい注意</summary>

- 自分への返信の通知は、アプリを開いている間だけ届きます。
- 読んだスレのログは自動では消えません。設定の「データ」で削除できます。
- 5ch の仕様や運営の方針が変わると、読み書きできなくなることがあります。

</details>

## アンインストール（推奨の削除方法）

アプリをゴミ箱に入れただけでは、保存データは消えません。次の順で削除してください。**読んだスレのログや設定は、消すと元に戻せません。** 過去ログになったスレは取り直せません。

1. `⌘,` で設定を開き、「データ」の「いたまえを削除…」を選び、「削除して終了」を押す
2. Finder で開いた場所にある `Itamae.app`（いたまえ）をゴミ箱に入れる
3. macOS が管理するフォルダの枠と、アプリの中から更新したときにできる空のフォルダは、アプリから消せないので残ります。これも消したい場合は、Finder の「移動」→「フォルダへ移動…」で次の場所を開き、手で消してください
   - `~/Library/Containers/io.github.ninjin0802.itamae`
   - `~/Library/Application Scripts/io.github.ninjin0802.itamae`
   - `~/Library/Caches/io.github.ninjin0802.itamae`（アプリの中から更新したことがある場合）

先にアプリをゴミ箱に入れてしまった場合は、保存データが残っています。3 の手順で消せます。

## 本物かの確かめ方

SHA-256 は[配布ページ（Release）](https://github.com/ninjin0802/Itamae/releases/latest)に載せています。手元の dmg と同じ値か確かめてから開いてください。ターミナルで次を実行します（ファイル名は手元のものに合わせます）。

```sh
shasum -a 256 ~/Downloads/Itamae-0.2.0.dmg
```

値が違う場合は開かないでください。

## 開発に参加する

ビルドとテストの手順は [CONTRIBUTING.md](CONTRIBUTING.md)、仕様は [docs/specs/SPEC.md](docs/specs/SPEC.md) にあります。

## 不具合の報告

[GitHub の Issues](https://github.com/ninjin0802/Itamae/issues) だけで受け付けます。

## ライセンス

[MIT License](LICENSE)。Copyright (c) 2026 ninjin

更新には [Sparkle](https://sparkle-project.org/)（[ライセンス](Itamae/Resources/Licenses/Sparkle-LICENSE.txt)）を使っています。同梱しているフォント Monapo は [IPA フォントライセンス v1.0](Itamae/Resources/Fonts/IPA_Font_License_Agreement_v1.0.txt) です。

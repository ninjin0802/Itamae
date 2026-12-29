# 開発の手引き

## ビルドとテスト

アプリのビルドとテストには Mac と Xcode が必要です（Xcode 27.3 で確認）。

```sh
# アプリのテスト
xcodebuild test -project Itamae.xcodeproj -scheme Itamae -destination 'platform=macOS'

# アプリのビルド
xcodebuild build -project Itamae.xcodeproj -scheme Itamae -configuration Release -destination 'platform=macOS'
```

通信・解析・保存を受け持つ `ItamaeCore` は、Linux でもテストできます。テストは 5ch に接続しません。

```sh
docker compose run --rm dev swift test --package-path ItamaeCore
```

紹介サイトは `sh scripts/site.sh` で `_site/` を作り、`_site/index.html` を開いて確かめます。

公開する版は、`v*` のタグを push すると GitHub Actions がビルドして Release の下書きを作ります。手元で確かめる dmg は `scripts/release.sh` で作ります。コミットしていない変更がなく、`HEAD` に `Config/Version.xcconfig` の番号と同じタグ（例: `v0.1.0`）があるときだけ作れます。

仕様は [docs/specs/SPEC.md](docs/specs/SPEC.md) にあります。

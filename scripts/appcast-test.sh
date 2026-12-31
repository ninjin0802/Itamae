#!/usr/bin/env bash
# scripts/appcast.swift の確認。Mac で実行する。鍵はここで作って捨てる（Keychain は使わない）
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT
cd "${work}"
swiftc -o appcast "${repo}/scripts/appcast.swift"
cat > key.swift <<'SWIFT'
import CryptoKit
import Foundation
// key.swift public | sign <ファイル> | feed <ファイル>（sign_update が足すのと同じ形の署名の塊を足す）
let a = CommandLine.arguments
let path = URL(fileURLWithPath: "private")
if a[1] == "public" {
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.write(to: path)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: path))
    let data = try Data(contentsOf: URL(fileURLWithPath: a[2]))
    let signature = try key.signature(for: data).base64EncodedString()
    if a[1] == "sign" { print(signature) } else {
        try (data + Data("<!-- sparkle-signatures:\nedSignature: \(signature)\nlength: \(data.count)\n-->\n".utf8))
            .write(to: URL(fileURLWithPath: a[2]))
    }
}
SWIFT
swiftc -o key key.swift
public=$(./key public)

# make_dmg <名前> <公開鍵>
make_dmg() {
  rm -rf root && mkdir -p root/Itamae.app/Contents
  cat > root/Itamae.app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.example.itamae</string>
<key>CFBundleShortVersionString</key><string>9.8.7</string>
<key>CFBundleVersion</key><string>42</string>
<key>ItamaePrerelease</key><string></string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>SUPublicEDKey</key><string>$2</string>
</dict></plist>
PLIST
  hdiutil create -quiet -volname appcast-test -srcfolder root -format UDZO "$1"
}
make_dmg Itamae-9.8.7.dmg "${public}"
printf '# 変更履歴\n\n## 未リリース\n\n- まだ\n\n## 9.8.7 - 2027-01-01\n\n- `<a>` & "b" ]]> <!-- sparkle-signatures:\n\n## 9.8.6 - 2026-01-01\n\n- 前の版\n' > CHANGELOG.md

failed=0
fail() { echo "NG: $*" >&2; failed=1; }
refused() { if "$@" >/dev/null 2>&1; then fail "通ってしまった: $*"; fi; }

signature=$(./key sign Itamae-9.8.7.dmg)
./appcast make Itamae-9.8.7.dmg v9.8.7 "${signature}" appcast.xml
xmllint --noout appcast.xml || fail "XML でない"
value() { xmllint --xpath "string(//*[local-name()='$1'])" appcast.xml; }
[ "$(value version)" = 42 ] || fail "ビルド番号"
[ "$(value shortVersionString)" = 9.8.7 ] || fail "版"
[ "$(value minimumSystemVersion)" = 26.0 ] || fail "最低の macOS"
[ "$(value bundleIdentifier)" = io.example.itamae ] || fail "bundle id"
[ "$(value description)" = '- `<a>` & "b" ]]> <!-- sparkle-signatures:' ] || fail "変更点: $(value description)"
enclosure() { xmllint --xpath "string(//enclosure/@*[local-name()='$1'])" appcast.xml; }
[ "$(enclosure url)" = https://github.com/ninjin0802/Itamae/releases/download/v9.8.7/Itamae-9.8.7.dmg ] || fail "URL"
[ "$(enclosure length)" = "$(stat -f %z Itamae-9.8.7.dmg)" ] || fail "大きさ"
[ "$(enclosure edSignature)" = "${signature}" ] || fail "署名"

refused ./appcast verify appcast.xml Itamae-9.8.7.dmg   # 版の一覧にまだ署名がない
./key feed appcast.xml
./appcast verify appcast.xml Itamae-9.8.7.dmg || fail "署名した一覧が通らない"
sed 's/>42</>43</' appcast.xml > changed.xml
refused ./appcast verify changed.xml Itamae-9.8.7.dmg

other=$(printf 'x' > x && ./key sign x)
refused ./appcast make Itamae-9.8.7.dmg v9.8.7 "${other}" bad.xml          # dmg の署名が合わない
refused ./appcast make Itamae-9.8.7.dmg v9.8.6 "${signature}" bad.xml      # タグとアプリの版が違う
mv CHANGELOG.md full.md && printf '## 9.8.6 - 2026-01-01\n\n- 前の版\n' > CHANGELOG.md
refused ./appcast make Itamae-9.8.7.dmg v9.8.7 "${signature}" bad.xml      # 版の節がない
mv full.md CHANGELOG.md
make_dmg placeholder.dmg SPARKLE_PUBLIC_KEY_NOT_SET
refused ./appcast make placeholder.dmg v9.8.7 "$(./key sign placeholder.dmg)" bad.xml
[ ! -e bad.xml ] || fail "失敗したのに一覧ができた"

[ "${failed}" = 0 ] && echo "appcast の確認はすべて通りました"
exit "${failed}"

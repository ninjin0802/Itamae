#!/usr/bin/env bash
# 埋め込んだ Sparkle から要らないものを除いて arm64 だけにし、内側から簡易署名し直す（仕様書11章）
# 使い方: scripts/slim.sh <Itamae.app>
set -euo pipefail

die() { echo "中止: $*" >&2; exit 1; }

app=$1
framework="${app}/Contents/Frameworks/Sparkle.framework"
current="${framework}/Versions/B"
[ -d "${current}" ] || die "${current} がありません（Sparkle の版が変わったら、ここを直す）"

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT
# アプリは最後に同じ権限で署名し直す
codesign -d --entitlements - --xml "${app}" >"${work}/entitlements" 2>/dev/null

# 通信の権限はアプリが持つので Downloader は使わない。ヘッダーはビルドするときだけ使う
rm -rf "${current}/XPCServices/Downloader.xpc"
for name in Headers PrivateHeaders Modules; do
  rm -rf "${current}/${name}" "${framework:?}/${name}"
done

while IFS= read -r file; do
  archs=$(lipo -archs "${file}" 2>/dev/null) || continue
  if [ "${archs}" != arm64 ]; then
    lipo "${file}" -thin arm64 -output "${work}/thin"
    cat "${work}/thin" >"${file}"
  fi
done < <(find "${framework}" -type f -perm +111)

for target in "${current}/XPCServices/Installer.xpc" "${current}/Updater.app" "${current}/Autoupdate" "${framework}"; do
  codesign -f -s - -o runtime --preserve-metadata=entitlements "${target}"
done
codesign -f -s - -o runtime --entitlements "${work}/entitlements" "${app}"
codesign --verify --deep --strict "${app}"

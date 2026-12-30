#!/usr/bin/env bash
# background.tiff と DS_Store を作り直す。背景や配置を変えたときだけ Mac で実行し、できた2つをコミットする
# 使い方: PYTHON=<ds_store と mac_alias を入れた python> scripts/dmg/make.sh
set -euo pipefail
cd "$(dirname "$0")"

# /var は /private/var への別名。実体の場所でないと、参照の中の相対パスが崩れる
work=$(cd "$(mktemp -d)" && pwd -P)
volume="${work}/volume"
# 外す前の rm は読み取り専用のボリュームで失敗するだけ
trap 'hdiutil detach -quiet "${volume}" 2>/dev/null || true; rm -rf "${work}"' EXIT

swiftc -o "${work}/render" render.swift
"${work}/render" "${PWD}"

# release.sh の dmg と同じ並びの、同じ名前のボリュームで参照を作る
mkdir -p "${work}/dmg/.background" "${work}/dmg/Itamae.app"
cp background.tiff "${work}/dmg/.background/"
ln -s /Applications "${work}/dmg/Applications"
hdiutil create -quiet -volname "いたまえ" -srcfolder "${work}/dmg" -fs HFS+ -format UDRW "${work}/template.dmg"
# 開いている同じ名前のボリュームに触れないように、一時フォルダーに付ける
mkdir "${volume}"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "${volume}" "${work}/template.dmg"
"${PYTHON:-python3}" dsstore.py "${volume}" "${work}/DS_Store"
cp "${work}/DS_Store" DS_Store

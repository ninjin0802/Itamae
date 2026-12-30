#!/usr/bin/env bash
# 配布用の dmg を作る。Mac で実行する。push もアップロードもしない
# 使い方: scripts/release.sh
# 注意: macOS の bash は全角文字まで変数名と読むことがあるので、変数は必ず ${} で囲む
set -euo pipefail

die() { echo "中止: $*" >&2; exit 1; }

cd "$(dirname "$0")/.."

changes=$(git status --porcelain --untracked-files=normal)
[ -z "${changes}" ] || die "コミットしていない変更があります"$'\n'"${changes}"

setting() { sed -n "s/^$1[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p" Config/Version.xcconfig; }
version=$(setting MARKETING_VERSION)
prerelease=$(setting ITAMAE_PRERELEASE)
[ -n "${version}" ] || die "Config/Version.xcconfig に MARKETING_VERSION がありません"
version="${version}${prerelease:+-${prerelease}}"

tags=$(git tag --points-at HEAD)
grep -qxF "v${version}" <<<"${tags}" ||
  die "HEAD にタグ v${version} がありません（HEAD のタグ: ${tags:-なし}）"
[ "$(git cat-file -t "refs/tags/v${version}")" = tag ] ||
  die "v${version} が注釈付きタグではありません（git tag -a で付けてください）"

dmg="Itamae-${version}.dmg"
[ ! -e "${dmg}" ] || die "${dmg} が既にあります。上書きしないので、移すか消してから実行してください"

# 作りかけはすべて一時フォルダーに置き、完成した dmg だけを最後に移す
work=$(mktemp -d)
# 途中で止まっても、確かめるために付けた dmg を残さない
trap 'hdiutil detach -quiet -force "${work}/mnt" 2>/dev/null || true; rm -rf "${work}"' EXIT

xcodebuild build -quiet -project Itamae.xcodeproj -scheme Itamae -configuration Release \
  -destination 'platform=macOS' -derivedDataPath "${work}/build" \
  DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging
app="${work}/build/Build/Products/Release/Itamae.app"
codesign --verify --strict "${app}"
# 記号表などに、ビルドした人のパスが残っていたら配らない
leaks=$(LC_ALL=C grep -ral -e "/Users/" -e "$(pwd -P)" "${app}" || true)
[ -z "${leaks}" ] || die "アプリにビルド元のパスが残っています"$'\n'"${leaks}"

mkdir "${work}/dmg"
ditto "${app}" "${work}/dmg/Itamae.app"
ln -s /Applications "${work}/dmg/Applications"
cp LICENSE "${work}/dmg/LICENSE"
# ドラッグを案内する窓には出さない
chflags hidden "${work}/dmg/LICENSE"
# 窓の背景と配置（scripts/dmg/make.sh で作ったもの）。参照はボリューム名「いたまえ」で引く
mkdir "${work}/dmg/.background"
cp scripts/dmg/background.tiff "${work}/dmg/.background/background.tiff"
cp scripts/dmg/DS_Store "${work}/dmg/.DS_Store"
hdiutil create -quiet -volname "いたまえ" -srcfolder "${work}/dmg" -fs HFS+ -format UDZO "${work}/${dmg}"
hdiutil verify -quiet "${work}/${dmg}"
mkdir "${work}/mnt"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "${work}/mnt" "${work}/${dmg}"
missing=
cmp -s scripts/dmg/DS_Store "${work}/mnt/.DS_Store" &&
  cmp -s scripts/dmg/background.tiff "${work}/mnt/.background/background.tiff" || missing=1
# 読み取り専用なので、Spotlight などが使っていても外してよい
hdiutil detach -quiet -force "${work}/mnt"
[ -z "${missing}" ] || die "dmg に背景か .DS_Store が入っていません"

mv -n "${work}/${dmg}" "${dmg}" || { rm -f "${dmg}"; die "${dmg} を置けませんでした"; }
# mv -n は、先にファイルができていても成功で終わる
[ ! -e "${work}/${dmg}" ] || die "${dmg} が実行中に作られていました。上書きしていません"

echo "できました: ${PWD}/${dmg}"
shasum -a 256 "${dmg}"

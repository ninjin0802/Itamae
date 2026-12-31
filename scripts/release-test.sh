#!/usr/bin/env bash
# release.sh のビルド番号の確認を、一時のリポジトリで確かめる。Mac で実行する。ビルドはしない
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.invalid
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.invalid
repo="${work}/repo"
mkdir -p "${repo}/scripts" "${repo}/Config" "${repo}/Itamae/Resources"
cp scripts/release.sh "${repo}/scripts/"
cp Itamae/Resources/Info.plist "${repo}/Itamae/Resources/"
cd "${repo}"
git init -q
echo '*.dmg' >.gitignore

# 版とビルド番号を書いてタグを付ける。dmg を置くので、確認を通ればビルドの手前で止まる
tag() {
  printf 'MARKETING_VERSION = %s\nCURRENT_PROJECT_VERSION = %s\nITAMAE_PRERELEASE = %s\n' "$1" "$2" "${3:-}" >Config/Version.xcconfig
  git add -A
  git commit -qm "$1"
  git tag -a -m test "v$1${3:+-$3}"
  touch "Itamae-$1${3:+-$3}.dmg"
}
expect() { # 出るはずの文 [スクリプト]
  out=$("${2:-scripts/release.sh}" 2>&1) && { echo "失敗: 止まりませんでした: $1" >&2; exit 1; }
  grep -qF "$1" <<<"${out}" || { echo "失敗: 「$1」のはずが: ${out}" >&2; exit 1; }
}
passes="が既にあります"

tag 0.1.0 5
expect "${passes}" # 初めてのタグ
tag 0.2.0 5
expect "v0.1.0 の 5 より大きくありません" # 同じ番号
git tag -d v0.2.0 >/dev/null
tag 0.2.1 4
expect "v0.1.0 の 5 より大きくありません" # 小さい番号
git tag -d v0.2.1 >/dev/null
tag 0.3.0 6
expect "${passes}" # 大きい番号
tag 0.3.1 9 beta.1
expect "${passes}"
tag 0.4.0 7
expect "v0.3.1-beta.1 の 9 より大きくありません" # 試験版も比べる
tag 0.5.0 10
expect "${passes}"
git clone -q --depth 1 "file://${repo}" "${work}/shallow"
expect "浅い clone" "${work}/shallow/scripts/release.sh"
echo "release.sh の確認はすべて通りました"

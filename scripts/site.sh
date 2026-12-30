#!/bin/sh
# 紹介サイトの公開物を _site/ に作る。画像は docs/images/ の1か所に置き、ここで写す
set -eu
cd "$(dirname "$0")/.."
rm -rf _site
mkdir -p _site/images
cp -R site/. _site/
for n in icon hero-light hero-dark feature-lightweight feature-lightweight-dark feature-tree feature-tree-dark \
         feature-media feature-media-dark feature-search feature-search-dark; do
  cp "docs/images/$n.png" _site/images/
done

# 公開するときは、ダウンロードのボタンだけを dmg へ直接向ける。指定がなければ配布ページのまま（手元の確認用）
if [ -n "${DMG_URL+set}" ]; then
  case $DMG_URL in https://*.dmg) ;; *) echo "中止: DMG_URL が dmg の URL ではありません: $DMG_URL" >&2; exit 1 ;; esac
  # sed の置き換える側で特別な文字を打ち消す
  url=$(printf '%s' "$DMG_URL" | sed 's/[\\&|]/\\&/g')
  sed "s|<a class=\"dl\" href=\"[^\"]*\">|<a class=\"dl\" href=\"$url\">|" site/index.html > _site/index.html
  grep -qF "<a class=\"dl\" href=\"$DMG_URL\">" _site/index.html ||
    { echo "中止: site/index.html に置き換えるダウンロードのリンクがありません" >&2; exit 1; }
fi

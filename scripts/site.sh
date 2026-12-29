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

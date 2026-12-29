Monapo（モナーポ）フォントについて

このアプリは、アスキーアートを表示するために monapo.ttf を同梱しています。

入手元: Debian の fonts-monapo 20170722（改変していません）
https://deb.debian.org/debian/pool/main/f/fonts-monapo/fonts-monapo_20170722.orig.tar.xz
上の書庫には、作成に使った fontforge のスクリプトと元のフォントも入っています。

monapo.ttf は、IPA Pゴシックの漢字と、モナーフォント（パブリックドメイン）を組み合わせた派生プログラムです。
「IPA フォントライセンス v1.0」（同梱の IPA_Font_License_Agreement_v1.0.txt）の下で配布します。
作成: 2007-2011 情報処理推進機構（IPA）、2009-2017 UTUMI Hirosi

元の IPA フォントへの置き換え方
1. https://moji.or.jp/ipafont/ipa00303/ から IPA Pゴシック（ipagp.ttf）を入手する
2. いたまえ.app を右クリックして「パッケージの内容を表示」を選ぶ
3. Contents/Resources/monapo.ttf を、入手した ipagp.ttf で上書きする（ファイル名は monapo.ttf のまま）
4. ターミナルで署名し直す: codesign --force --sign - --preserve-metadata=entitlements,flags （いたまえ.app の場所）

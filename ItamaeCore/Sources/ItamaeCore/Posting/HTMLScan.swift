// コメントと script / style はまるごと1つに切り出し、中の字をタグや目印と取り違えない。
// 引用符の中の > でタグを切らない(= の扱いを1通りにして、閉じていないタグで後戻りが爆発しないようにする)。
// 取り出す値: コメントの中身、閉じタグの /、タグ名、属性
var htmlToken: Regex<(Substring, Substring?, Substring?, Substring?, Substring?)> {
    /<!--(.*?)(?:-->|\z)|<script\b.*?(?:<\/script\s*>|\z)|<style\b.*?(?:<\/style\s*>|\z)|<(\/?)([A-Za-z][A-Za-z0-9]*)((?:[^>=]|=\s*"[^"]*"|=\s*'[^']*'|=(?!\s*["']))*)>/
        .ignoresCase().dotMatchesNewlines().matchingSemantics(.unicodeScalar)
}

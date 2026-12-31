// Release に添付する appcast.xml を作り、署名を配るアプリの公開鍵で確かめる。Mac で、リポジトリの一番上で実行する
//   swift scripts/appcast.swift make <dmg> <タグ> <dmg の署名> <出力> [dmg を置く URL の前半]
//   swift scripts/appcast.swift verify <署名した appcast.xml> <dmg>
import CryptoKit
import Foundation

func die(_ message: String) -> Never {
    FileHandle.standardError.write(Data("中止: \(message)\n".utf8))
    exit(1)
}

/// dmg の中のアプリの Info.plist。配る物そのものから読む
func appInfo(_ dmg: String) -> [String: Any] {
    let mount = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    func hdiutil(_ arguments: [String]) -> Int32 {
        do {
            let process = try Process.run(URL(filePath: "/usr/bin/hdiutil"), arguments: arguments)
            process.waitUntilExit()
            return process.terminationStatus
        } catch { die("hdiutil を実行できません: \(error)") }
    }
    do { try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true) } catch { die("\(error)") }
    guard hdiutil(["attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount.path, dmg]) == 0 else { die("\(dmg) を開けません") }
    let apps = ((try? FileManager.default.contentsOfDirectory(atPath: mount.path)) ?? []).filter { $0.hasSuffix(".app") }
    let info = apps.count == 1 ? NSDictionary(contentsOf: mount.appending(path: "\(apps[0])/Contents/Info.plist")) as? [String: Any] : nil
    _ = hdiutil(["detach", "-quiet", "-force", mount.path])
    try? FileManager.default.removeItem(at: mount)
    guard let info else { die("\(dmg) にアプリが1つ入っていません") }
    return info
}

func string(_ info: [String: Any], _ key: String) -> String {
    guard let value = info[key] as? String else { die("Info.plist に \(key) がありません") }
    return value
}

func read(_ path: String) -> Data {
    guard let data = FileManager.default.contents(atPath: path) else { die("\(path) を読めません") }
    return data
}

func check(_ data: Data, _ signature: String, _ info: [String: Any], _ what: String) {
    guard let raw = Data(base64Encoded: string(info, "SUPublicEDKey")),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { die("SUPublicEDKey が公開鍵ではありません") }
    guard let signed = Data(base64Encoded: signature), key.isValidSignature(signed, for: data) else {
        die("\(what) の署名が、アプリの公開鍵と合いません")
    }
}

func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

/// CHANGELOG.md の `## <版> - 日付` から次の版の見出しまで
func notes(_ version: String) -> String {
    let lines = String(decoding: read("CHANGELOG.md"), as: UTF8.self).components(separatedBy: "\n")
    let section = lines.drop { !($0 == "## \(version)" || $0.hasPrefix("## \(version) ")) }.dropFirst()
        .prefix { !$0.hasPrefix("## ") }
    let text = section.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { die("CHANGELOG.md に \(version) の節がありません") }
    return text
}

func make(dmg: String, tag: String, signature: String, output: String, base: String) {
    let info = appInfo(dmg)
    let data = read(dmg)
    check(data, signature, info, dmg)
    let short = string(info, "CFBundleShortVersionString"), prerelease = string(info, "ItamaePrerelease")
    let version = prerelease.isEmpty ? short : "\(short)-\(prerelease)"
    guard tag == "v\(version)" else { die("タグ \(tag) とアプリの版 \(version) が違います") }
    let url = "\(base)/\(tag)/\(URL(filePath: dmg).lastPathComponent)"
    let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
        <channel>
        <title>いたまえ</title>
        <sparkle:bundleIdentifier>\(escape(string(info, "CFBundleIdentifier")))</sparkle:bundleIdentifier>
        <item>
        <title>\(escape(version))</title>
        <sparkle:version>\(escape(string(info, "CFBundleVersion")))</sparkle:version>
        <sparkle:shortVersionString>\(escape(prerelease.isEmpty ? short : "\(short) \(prerelease)"))</sparkle:shortVersionString>
        <sparkle:minimumSystemVersion>\(escape(string(info, "LSMinimumSystemVersion")))</sparkle:minimumSystemVersion>
        <description sparkle:format="markdown">\(escape(notes(version)))</description>
        <enclosure url="\(escape(url))" length="\(data.count)" type="application/octet-stream" sparkle:edSignature="\(escape(signature))"/>
        </item>
        </channel>
        </rss>

        """
    do {
        _ = try XMLDocument(xmlString: xml)
        try Data(xml.utf8).write(to: URL(filePath: output))
    } catch { die("appcast.xml を作れません: \(error)") }
}

/// sign_update が末尾に足す署名を、Sparkle と同じ読み方で確かめる
func verify(feed: String, dmg: String) {
    let data = read(feed)
    guard let block = data.range(of: Data("<!-- sparkle-signatures:\n".utf8), options: .backwards) else { die("\(feed) に署名がありません") }
    var fields: [String: String] = [:]
    for line in String(decoding: data[block.upperBound...], as: UTF8.self).split(separator: "\n") {
        let parts = line.split(separator: ":", maxSplits: 1)
        if parts.count == 2 { fields[String(parts[0])] = parts[1].trimmingCharacters(in: .whitespaces) }
    }
    let content = data[..<block.lowerBound]
    guard fields["length"] == String(content.count) else { die("\(feed) の長さが署名と合いません") }
    check(content, fields["edSignature"] ?? "", appInfo(dmg), feed)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "make" where arguments.count == 5 || arguments.count == 6:
    make(dmg: arguments[1], tag: arguments[2], signature: arguments[3], output: arguments[4],
         base: arguments.count == 6 ? arguments[5] : "https://github.com/ninjin0802/Itamae/releases/download")
case "verify" where arguments.count == 3:
    verify(feed: arguments[1], dmg: arguments[2])
default:
    die("使い方はファイルの先頭を見てください")
}

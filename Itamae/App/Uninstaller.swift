import AppKit

/// 「いたまえを削除…」。どこを消すかはすべて呼ぶ側が渡し、本物を渡すのは AppDelegate だけ
@MainActor struct Uninstaller {
    /// 中身を全部消すフォルダと、丸ごと消すもの。どちらも `root`（Sandbox の Data）から
    private static let emptied = ["Library/Caches", "tmp"]
    private static let removed = ["Library/Application Support/Itamae", "Library/WebKit", "Library/HTTPStorages",
                                  "Library/Cookies", "Library/Saved Application State"]

    let root: URL
    let defaults: UserDefaults
    let domain: String
    let cookies: HTTPCookieStorage
    let cache: URLCache
    let removeNotifications: () -> Void
    let isSending: () -> Bool
    let isUpdating: () -> Bool
    let isRunningElsewhere: () -> Bool
    let confirm: (_ message: String) -> Bool
    let notify: (_ title: String, _ message: String) -> Void
    /// 通信と予定と保存を止める
    let stop: () -> Void
    let reveal: () -> Void
    let terminate: () -> Void

    /// Sandbox の外で動いていると、同じ名前のフォルダは利用者みんなのものになる
    static func isContainer(_ home: URL, of identifier: String) -> Bool {
        home.standardizedFileURL.pathComponents.suffix(4) == ["Library", "Containers", identifier, "Data"]
    }

    func run() {
        guard !isBlocked() else { return }
        let size = ByteCountFormatter.string(fromByteCount: Int64(totalBytes()), countStyle: .file)
        guard confirm("""
            消えるもの: 設定、お気に入り、既読位置、下書き、NG、読んだスレのログ、画像、Cookie
            合計サイズ: \(size)

            元に戻せません。過去ログになったスレは取り直せません。
            """),
            // 確認を読んでいる間に変わることがある
            !isBlocked()
        else { return }
        stop()
        cookies.removeCookies(since: .distantPast)
        cache.removeAllCachedResponses()
        removeNotifications()
        let left = removeFiles()
        if !left.isEmpty {
            notify("一部を消せませんでした", """
                残っているもの:
                \(left.joined(separator: "\n"))

                いたまえを終了します。もう一度消すには、開き直して「いたまえを削除…」を選んでください。
                """)
        }
        // ウインドウの位置なども入っているので、最後に消す。知らせを出している間に書かれた分も残さない
        defaults.removePersistentDomain(forName: domain)
        if left.isEmpty { reveal() }
        // 消した後のアプリは使い続けさせない
        terminate()
    }

    /// 終了するときなどに、AppKit がウインドウの位置や分割の幅を書き戻さないようにする
    static func forgetLayout(of windows: [NSWindow]) {
        for window in windows {
            window.setFrameAutosaveName("")
            window.isRestorable = false
            (window.contentViewController as? NSSplitViewController)?.splitView.autosaveName = nil
            window.contentViewController?.children.compactMap { $0 as? ContentSplitViewController }.forEach { $0.forget() }
            window.orderOut(nil)
        }
    }

    private func isBlocked() -> Bool {
        let reason: String
        if isSending() {
            reason = "書き込みの結果を待っています。終わってから、もう一度選んでください。"
        } else if isUpdating() {
            // 入れ替えはアプリの終了を待っているので、消して終了すると始まる
            reason = "更新の途中です。いたまえをいったん終了してから、もう一度選んでください（更新の準備ができていれば、終了のときに入ります）。"
        } else if isRunningElsewhere() {
            reason = "いたまえがもう1つ動いています。そちらを終了してから、もう一度選んでください。"
        } else {
            return false
        }
        notify("今は削除できません", reason)
        return true
    }

    // 途中のリンクをたどると `root` の外を消すので、実際の場所を確かめる
    private func isInside(_ folder: URL) -> Bool {
        (folder.resolvingSymlinksInPath().path + "/").hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    /// 消すもの。調べられなかった場所は `failed` に入れる
    private func targets() -> (found: [URL], failed: [String]) {
        var found: [URL] = [], failed: [String] = []
        for path in Self.emptied {
            let folder = root.appending(path: path)
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            do {
                guard isInside(folder) else { throw CocoaError(.fileWriteNoPermission) }
                found += try FileManager.default.contentsOfDirectory(atPath: folder.path).map { folder.appending(path: $0) }
            } catch {
                failed.append(path)
            }
        }
        for path in Self.removed {
            let item = root.appending(path: path)
            // リンク先がなくても見つかるように、リンクをたどらずに調べる
            guard (try? FileManager.default.attributesOfItem(atPath: item.path)) != nil else { continue }
            if isInside(item.deletingLastPathComponent()) { found.append(item) } else { failed.append(path) }
        }
        return (found, failed)
    }

    /// 消せなかったもの
    private func removeFiles() -> [String] {
        var (found, failed) = targets()
        for item in found {
            do {
                try FileManager.default.removeItem(at: item)
            } catch CocoaError.fileNoSuchFile {
            } catch {
                failed.append(item.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/"))
            }
        }
        return failed
    }

    private func totalBytes() -> Int {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        func bytes(_ url: URL) -> Int {
            let values = try? url.resourceValues(forKeys: keys)
            return values?.isRegularFile == true ? values?.fileSize ?? 0 : 0
        }
        return targets().found.reduce(0) { total, item in
            let inner = FileManager.default.enumerator(at: item, includingPropertiesForKeys: Array(keys))
            return total + bytes(item) + (inner?.reduce(0) { $0 + (($1 as? URL).map(bytes) ?? 0) } ?? 0)
        }
    }
}

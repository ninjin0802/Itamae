import AppKit
import Sparkle
import Testing
@testable import Itamae

@MainActor struct UpdaterTests {
    private func value(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }

    @Test func 更新の一覧はhttpsの配布ページから取る() {
        #expect(value("SUFeedURL") as? String == "https://github.com/ninjin0802/Itamae/releases/latest/download/appcast.xml")
    }

    @Test func 一日1回確かめ勝手に入れず情報を送らない() {
        #expect(value("SUEnableAutomaticChecks") as? Bool == true)
        #expect(value("SUScheduledCheckInterval") as? Int == 86400)
        #expect(value("SUAllowsAutomaticUpdates") as? Bool == false)
        #expect(value("SUEnableSystemProfiling") as? Bool == false)
    }

    @Test func 署名を確かめてから展開する() {
        #expect(value("SUVerifyUpdateBeforeExtraction") as? Bool == true)
        #expect(value("SURequireSignedFeed") as? Bool == true)
        #expect(value("SURequireFeedBundleIdentifier") as? Bool == true)
        #expect(value("SUEnableInstallerLauncherService") as? Bool == true)
        #expect(value("SUPublicEDKey") is String)
        #expect(value("SUEnableJavaScript") == nil && value("NSAppTransportSecurity") == nil)
    }

    @Test func 公開鍵が入っていて目印ではない() {
        let key = value("SUPublicEDKey") as? String
        #expect(key != "SPARKLE_PUBLIC_KEY_NOT_SET")
        #expect(AppUpdater.isConfigured(publicKey: key))
    }

    @Test func テストの実行中はupdaterを作らない() throws {
        #expect(try #require(NSApp.delegate as? AppDelegate).updater == nil)
    }

    @Test func 公開鍵が目印のままなら動かさない() {
        #expect(!AppUpdater.isConfigured(publicKey: "SPARKLE_PUBLIC_KEY_NOT_SET"))
        #expect(!AppUpdater.isConfigured(publicKey: nil))
        #expect(AppUpdater.isConfigured(publicKey: Data(count: 32).base64EncodedString()))
    }

    private func settings(_ s: Screen, _ updater: FakeUpdater?) -> SettingsWindowController {
        SettingsWindowController(model: s.model, preferences: s.preferences,
                                 cookies: URLSessionConfiguration.ephemeral.httpCookieStorage!, updater: updater)
    }

    @Test func 自動で確かめるかはupdaterの値を出して書く() {
        let s = Screen(); defer { s.clean() }
        let fake = FakeUpdater()
        fake.automaticallyChecksForUpdates = false
        let c = settings(s, fake)
        #expect(c.checksUpdates.title == "新しい版を自動で確かめる" && c.checksUpdates.isEnabled)
        #expect(c.checksUpdates.state == .off)
        c.checksUpdates.performClick(nil)
        #expect(fake.automaticallyChecksForUpdates)
        // Sparkle の側で変わった値は、開き直すと出る
        fake.automaticallyChecksForUpdates = false
        c.showWindow(nil)
        #expect(c.checksUpdates.state == .off)
        c.close()
    }

    @Test func 初期設定に戻すと自動で確かめるがオン() {
        let s = Screen(); defer { s.clean() }
        let fake = FakeUpdater()
        fake.automaticallyChecksForUpdates = false
        let c = settings(s, fake)
        c.reset.performClick(nil)
        #expect(fake.automaticallyChecksForUpdates && c.checksUpdates.state == .on)
    }

    @Test func updaterがなければ切り替えは使えない() {
        let s = Screen(); defer { s.clean() }
        #expect(!settings(s, nil).checksUpdates.isEnabled)
    }

    @Test func クレジットにSparkleとライセンスの全文を出す() throws {
        let credits = CreditsWindowController()
        var opened: [URL] = []
        credits.openURL = { opened.append($0) }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let views = all(credits.window!.contentView!)
        #expect(views.contains { ($0 as? NSTextField)?.stringValue.contains("Sparkle") == true })
        credits.sparkleLicense.performClick(nil)
        let text = try String(contentsOf: try #require(opened.first), encoding: .utf8)
        for part in ["Andy Matuschak", "EXTERNAL LICENSES", "Colin Percival", "Yuta Mori", "Orson Peters", "Mark Hamlin"] {
            #expect(text.contains(part), "\(part)")
        }
    }

    @Test func 削除を始めた後は更新を確かめない() throws {
        // 始めないので、通信も予定もない
        let app = AppUpdater(starting: false) { _ in false }
        let updater = try #require(app.updater)
        #expect(throws: Never.self) { try app.updater(updater, mayPerform: .updatesInBackground) }
        app.disable()
        #expect(throws: (any Error).self) { try app.updater(updater, mayPerform: .updatesInBackground) }
        #expect(throws: (any Error).self) { try app.updater(updater, mayPerform: .updates) }
    }
}

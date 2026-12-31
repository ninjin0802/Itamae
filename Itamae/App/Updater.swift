import AppKit
import Sparkle

/// メニューと設定が使う、更新の操作。テストでは差し替える
@MainActor protocol Updating: AnyObject {
    var canCheckForUpdates: Bool { get }
    /// 確認、ダウンロード、入れ替え待ちの途中
    var sessionInProgress: Bool { get }
    var automaticallyChecksForUpdates: Bool { get set }
    func checkForUpdates()
}

extension SPUUpdater: Updating {}

/// Sparkle の標準の画面で更新する。テストの実行中は作らない
@MainActor final class AppUpdater: NSObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?
    /// 今は入れ替えを待たせるなら true。渡した処理を後で呼ぶと入れ替わる
    private let postpone: (@escaping () -> Void) -> Bool

    var updater: SPUUpdater? { controller?.updater }

    // 公開鍵が目印のままの手元のビルドでは動かさない（Sparkle が起動のたびにエラーの窓を出す）
    static func isConfigured(publicKey: String?) -> Bool {
        publicKey.flatMap { Data(base64Encoded: $0) }?.count == 32
    }

    init(postpone: @escaping (@escaping () -> Void) -> Bool) {
        self.postpone = postpone
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        postpone(installHandler)
    }
}

import Foundation
import ItamaeCore

extension AppModel {
    // MARK: - 知らせる文

    static let goneNotice = "このスレは過去ログになりました"

    func fail(_ request: Request, _ error: any Error) {
        let message = Self.message("読み込めませんでした", error)
        notice = message
        failure = (message, request)
    }

    func saveFailed(_ error: any Error) {
        notice = "保存できませんでした（\(error.localizedDescription)）"
    }

    func showWait(_ wait: TimeInterval) {
        waitNotice = Self.waitMessage(wait)
        notice = waitNotice
    }

    static func waitMessage(_ wait: TimeInterval) -> String {
        "あと \(Int(wait.rounded(.up))) 秒で更新できます"
    }

    static func message(_ prefix: String, _ error: any Error) -> String {
        let reason: String
        switch error {
        case let error as PostError: return error.localizedDescription
        case let error as URLError where error.code == .notConnectedToInternet: return "インターネットに接続できません"
        case let error as URLError: reason = "\(error.code.rawValue)"
        case FetchError.http(let status): reason = "\(status)"
        case FetchError.tooLarge: reason = "応答が大きすぎます"
        case FetchError.invalidAddress: reason = "アドレスが正しくありません"
        case FetchError.invalidContent: reason = "5ch の応答が正しくありません"
        default: reason = error.localizedDescription
        }
        return "\(prefix)（\(reason)）"
    }
}

import Foundation

enum AppInfo {
    static var version: String { value("CFBundleShortVersionString") }
    static var build: String { value("CFBundleVersion") }
    static var displayVersion: String {
        displayVersion(version: version, prerelease: value("ItamaePrerelease"), build: build)
    }

    static func displayVersion(version: String, prerelease: String, build: String) -> String {
        let name = prerelease.isEmpty ? version : "\(version) \(prerelease)"
        return "バージョン \(name)（ビルド \(build)）"
    }

    private static func value(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}

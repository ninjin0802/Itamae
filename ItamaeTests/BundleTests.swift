import Foundation
import Testing
@testable import Itamae

@MainActor struct BundleTests {
    @Test(arguments: [("", "バージョン 0.1.0（ビルド 1）"), ("beta.1", "バージョン 0.1.0 beta.1（ビルド 1）")])
    func displayVersion(prerelease: String, expected: String) {
        #expect(AppInfo.displayVersion(version: "0.1.0", prerelease: prerelease, build: "1") == expected)
    }

    // 番号は Version.xcconfig で上がるので、値ではなく Info.plist に渡っていることを見る
    @Test func versionComesFromInfoPlist() {
        #expect(!AppInfo.version.isEmpty && !AppInfo.version.contains("$"))
        #expect(Int(AppInfo.build) != nil)
        #expect(Bundle.main.object(forInfoDictionaryKey: "ItamaePrerelease") is String)
        #expect(AppInfo.displayVersion.hasPrefix("バージョン \(AppInfo.version)"))
    }

    @Test func identity() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "いたまえ")
        #expect(Bundle.main.bundleIdentifier == "io.github.ninjin0802.itamae")
    }
}

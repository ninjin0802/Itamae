// URL や保存先の組み立てに使う名前の検査。%2F などで別の宛先にならないよう、使える文字だけを通す
public func isAllowedHost(_ host: String) -> Bool { host.wholeMatch(of: /[A-Za-z0-9.\-]+\.(?:5ch\.io|bbspink\.com)/) != nil }

func isBoardDirectory(_ directory: String) -> Bool { directory.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil }

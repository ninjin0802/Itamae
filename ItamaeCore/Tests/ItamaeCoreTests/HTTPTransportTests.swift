import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
private let streamType = Int32(SOCK_STREAM.rawValue)
#else
import Darwin
private let streamType = SOCK_STREAM
#endif
import Testing
@testable import ItamaeCore

@Test(arguments: [
    ("GET", "https://fox.5ch.io/a", true), ("GET", "https://phoebe.bbspink.com/a", true), ("GET", "https://evilbbspink.com/a", false),
    ("GET", "https://example.com/a", false), ("GET", "http://fox.5ch.io/a", false),
    ("POST", "https://fox.5ch.io/a", false), ("POST", "https://example.com/a", false),
])
func 転送に従うのは対象のドメインへのGETだけ(method: String, target: String, follows: Bool) {
    var original = URLRequest(url: URL(string: "https://egg.5ch.io/a")!)
    original.httpMethod = method
    #expect(URLSessionTransport.follows(original, to: URLRequest(url: URL(string: target)!)) == follows)
}

// 自分の中(127.0.0.1)だけで待ち受ける。外とは通信しない
private func listener() -> (socket: Int32, port: UInt16) {
    let server = socket(AF_INET, streamType, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    withUnsafeMutablePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            _ = bind(server, $0, length)
            _ = listen(server, 4)
            _ = getsockname(server, $0, &length)
        }
    }
    return (server, UInt16(bigEndian: address.sin_port))
}

private let transport = URLSessionTransport(session: URLSession(configuration: .ephemeral))

// 関数の判定が正しくても delegate が呼ばれなければ意味がないので、本物の URLSession で確かめる
@Test(.timeLimit(.minutes(1)), arguments: [("GET", 302), ("POST", 302), ("POST", 307), ("POST", 308)])
func 従わない転送は送り直さず3xxを返す(method: String, status: Int) async throws {
    let (server, port) = listener()
    defer { close(server) }
    Thread.detachNewThread {
        while true {
            let client = accept(server, nil, nil)
            if client < 0 { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = read(client, &buffer, buffer.count)
            // 転送先まで来たら 200 を返すので、従ってしまえばテストが失敗する
            let reply = String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self).contains(" /b ")
                ? "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                : "HTTP/1.1 \(status) Moved\r\nLocation: /b\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            _ = reply.withCString { write(client, $0, strlen($0)) }
            close(client)
        }
    }
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/a")!)
    request.httpMethod = method
    if method == "POST" { request.httpBody = Data("本文".utf8) }
    let (_, response) = try await transport.send(request)
    #expect(response.statusCode == status)
    #expect(response.url?.path == "/a")
}

@Test(.timeLimit(.minutes(1))) func キャンセルすると応答を待たずに終わる() async throws {
    let (server, port) = listener() // 受け付けないので応答は返らない
    defer { close(server) }
    let task = Task { try await transport.send(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)) }
    try await Task.sleep(for: .milliseconds(200))
    task.cancel()
    await #expect(throws: URLError(.cancelled)) { try await task.value }
}

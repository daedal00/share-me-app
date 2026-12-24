import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ShareMeKit

/// What really goes over the wire.
final class SharedConnectionTests: XCTestCase {
    private let pass = SharedPass(file: UUID(), server: site, token: SharedToken(), access: try! SharedAccess(startedBy: SharedIdentity()), myName: "Ana")

    func testRedirectsAreNotFollowed() async throws {
        let server = try OneServer { "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:\($0)/elsewhere\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" }
        let connection = SharedConnection { _ in ["X-App-Transaction": "proof"] }
        for request in [SharedRequest.goodbye(pass), try .start(pass)] {
            let reply = try await connection.send(request, to: server.url)
            XCTAssertEqual(reply.status, 307)
            XCTAssertEqual(SharedFailure(reply), .failed)
        }
        XCTAssertEqual(server.asked.count, 2)
        XCTAssertFalse(server.asked.contains { $0.contains("/elsewhere") })
    }

    func testMembersArentAskedWhoTheyAre() async throws {
        let server = try OneServer { _ in "HTTP/1.1 429 Too Many Requests\r\nRetry-After: 60\r\nSet-Cookie: a=b\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" }
        let connection = SharedConnection { _ in ["X-App-Transaction": "proof"] }
        let reply = try await connection.send(.goodbye(pass), to: server.url)
        XCTAssertEqual(reply.wait(Date()), 60)
        _ = try await connection.send(.start(pass), to: server.url)
        let asked = server.asked
        XCTAssertTrue(asked[0].contains("Bearer " + pass.token.text))
        XCTAssertFalse(asked[0].contains("X-App-Transaction"))
        XCTAssertTrue(asked[1].contains("X-App-Transaction: proof"))
        XCTAssertFalse(asked[1].contains("Bearer") || asked[1].contains("Cookie"))
    }

    func testFailuresSayNothingAboutTheRequest() async throws {
        let connection = SharedConnection { _ in throw URLError(.badURL, userInfo: ["address": "secret"]) }
        let nobody = URL(string: "http://127.0.0.1:1")!
        await assertFails(.offline) { try await connection.send(.goodbye(self.pass), to: nobody) }
        await assertFails(.unauthorized) { try await connection.send(.start(self.pass), to: nobody) }
        await assertFails(.off) { try await connection.send(.goodbye(self.pass), to: URL(string: "http://share.example")!) }
    }
}

/// Gives everyone the same answer, and remembers what it was sent.
private final class OneServer: @unchecked Sendable {
    let url: URL
    private let socket: Int32, lock = NSLock()
    private var texts: [String] = []
    var asked: [String] { lock.withLock { texts } }

    init(_ answer: (Int) -> String) throws {
        #if os(Linux)
        let kind = Int32(SOCK_STREAM.rawValue)
        #else
        let kind = SOCK_STREAM
        #endif
        #if canImport(Glibc)
        socket = Glibc.socket(AF_INET, kind, 0)
        #else
        socket = Darwin.socket(AF_INET, kind, 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let socket = socket
        let port: Int = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = bind(socket, $0, size); listen(socket, 5); getsockname(socket, $0, &size) }
            return Int(UInt16(bigEndian: $0.pointee.sin_port))
        }
        url = URL(string: "http://127.0.0.1:\(port)")!
        let reply = Data(answer(port).utf8)
        Thread.detachNewThread { [weak self] in
            while case let client = accept(socket, nil, nil), client >= 0 {
                var bytes = [UInt8](repeating: 0, count: 65_536)
                let count = recv(client, &bytes, bytes.count, 0)
                self?.lock.withLock { self?.texts.append(String(decoding: bytes.prefix(max(count, 0)), as: UTF8.self)) }
                _ = reply.withUnsafeBytes { send(client, $0.baseAddress, $0.count, 0) }
                close(client)
            }
        }
    }

    deinit { shutdown(socket, Int32(SHUT_RDWR)); close(socket) }
}

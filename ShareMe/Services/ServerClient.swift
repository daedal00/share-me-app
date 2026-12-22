import Foundation

/// Requests to the ShareMe server, or to someone's own, with proof of who's asking.
@MainActor
struct ServerClient {
    let store: ProStore

    static var usesOwnServer: Bool { AppConfig.ownServerURL != nil }
    static var baseURL: URL? { AppConfig.ownServerURL ?? AppConfig.hostedURL }

    enum Failure: Error { case notConfigured, unreachable }

    func send(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 20) async throws -> (Data, HTTPURLResponse) {
        guard let base = Self.baseURL else { throw Failure.notConfigured }
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if Self.usesOwnServer {
            if let token = AppConfig.ownServerToken { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        } else {
            let proofs = try await store.proofs()
            request.setValue(proofs.app, forHTTPHeaderField: "X-App-Transaction")
            if let pro = proofs.pro { request.setValue(pro, forHTTPHeaderField: "X-Pro-Transaction") }
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { throw Failure.unreachable }
        return (data, http)
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol SharedTransport: Sendable {
    func send(_ request: SharedRequest, to server: URL) async throws -> SharedReply
}

/// The real thing. It keeps no cookies or cache, follows no redirects and says nothing about a request that failed.
public final class SharedConnection: SharedTransport {
    private let session: URLSession
    private let proof: @Sendable (URL) async throws -> [String: String]

    /// `proof` gives the headers that show a server who's asking. Only for people who aren't members yet: who a member
    /// is stays out of everything else.
    public init(proof: @escaping @Sendable (URL) async throws -> [String: String]) {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        settings.timeoutIntervalForResource = 60
        session = URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
        self.proof = proof
    }

    deinit { session.finishTasksAndInvalidate() }

    func send(_ request: SharedRequest, to server: URL) async throws -> SharedReply {
        var http = try request.urlRequest(to: server)
        if request.token == nil {
            guard let headers = try? await proof(server) else { throw SharedFailure.unauthorized }
            for (name, value) in headers { http.setValue(value, forHTTPHeaderField: name) }
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: http) } catch {
            // Not the system's error, which has the address in it.
            let neverLeft: [URLError.Code] = [.notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed]
            throw (error as? URLError).map { neverLeft.contains($0.code) } == true ? SharedFailure.offline : .unreachable
        }
        guard let reply = response as? HTTPURLResponse else { throw SharedFailure.unreachable }
        return SharedReply(status: reply.statusCode, retryAfter: reply.value(forHTTPHeaderField: "Retry-After"), body: data)
    }
}

/// A redirect would take the token, or what's in the request, somewhere else. Ours never sends one.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

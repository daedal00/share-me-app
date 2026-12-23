import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol MetadataFetching: Sendable {
    func fetchMetadata(for url: URL) async throws -> LinkMetadata
}

/// The site answered, but won't show this app the post, or no longer has it. Asking again won't help.
public struct LinkRefused: Error {
    public init() {}
}

/// Reads what a page says about itself (Open Graph, oEmbed, JSON-LD), under the app's own name and without a login.
///
/// Some sites, Instagram above all, tell an app they don't know little or nothing. That's their choice to
/// make, so there's no second attempt under another name: the link is saved with whatever came with the share,
/// and the app asks for the caption instead.
public struct MetadataFetcher: MetadataFetching {
    public var timeout: TimeInterval
    private let session: URLSession
    private let oEmbedEndpoint: @Sendable (URL, SourcePlatform) -> URL?

    public init(timeout: TimeInterval = 8, session: URLSession? = nil) {
        self.init(timeout: timeout, session: session, oEmbedEndpoint: { Self.oEmbedEndpoint(for: $0, platform: $1) })
    }

    /// Tests point `oEmbedEndpoint` at themselves.
    init(timeout: TimeInterval, session: URLSession?, oEmbedEndpoint: @escaping @Sendable (URL, SourcePlatform) -> URL?) {
        self.timeout = timeout
        self.oEmbedEndpoint = oEmbedEndpoint
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeout
            config.timeoutIntervalForResource = timeout + 4
            config.httpAdditionalHeaders = ["Accept-Language": "en-US,en;q=0.9"]
            self.session = URLSession(configuration: config)
        }
    }

    /// Who is asking, on every request. The server uses the same name.
    static let userAgent = "ShareMe/1.0"

    public func fetchMetadata(for url: URL) async throws -> LinkMetadata {
        var link = PostIdentity.postURL(url) ?? url
        var page: Page?
        // A short link says nothing about the post until it has been followed.
        let isNamed = PostIdentity.namesPost(url)
        if !isNamed {
            page = try? await fetchPage(url)
            if let end = page?.end, let post = PostIdentity.followed(to: end) { link = post }
        }

        // oEmbed gives clean captions and thumbnails for TikTok and YouTube.
        var metadata: LinkMetadata?
        if let endpoint = oEmbedEndpoint(link, SourcePlatform.detect(from: link)) {
            metadata = try? await fetchOEmbed(endpoint)
        }
        if isNamed { page = try? await fetchPage(link) }
        let isRefused = page?.isRefusal == true
        if isNamed {
            // A removed post can lead to a home page or a profile, whose words aren't the post's.
            if PostIdentity.key(for: page?.end) != PostIdentity.key(for: link) { page = nil }
        }
        if let parsed = page?.metadata {
            metadata = metadata.map { Self.merge(primary: $0, secondary: parsed) } ?? parsed
        }

        // Even with nothing else to go on, knowing which post it is lets it play and be recognized.
        guard var result = metadata ?? (isNamed || link == url ? nil : LinkMetadata()) else {
            if isRefused { throw LinkRefused() }
            throw URLError(.cannotLoadFromNetwork)
        }
        if PostIdentity.namesPost(link) { result.url = link } else if result.url == nil { result.url = url }
        return result
    }

    static func oEmbedEndpoint(for url: URL, platform: SourcePlatform) -> URL? {
        let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? url.absoluteString
        switch platform {
        case .tiktok: return URL(string: "https://www.tiktok.com/oembed?url=\(encoded)")
        case .youtube: return URL(string: "https://www.youtube.com/oembed?format=json&url=\(encoded)")
        default: return nil
        }
    }

    /// Fields from `primary` win; `secondary` fills the gaps. Longer descriptions win since captions get truncated.
    static func merge(primary: LinkMetadata, secondary: LinkMetadata) -> LinkMetadata {
        var merged = primary
        merged.title = primary.title ?? secondary.title
        if let a = primary.description, let b = secondary.description {
            merged.description = b.count > a.count ? b : a
        } else {
            merged.description = primary.description ?? secondary.description
        }
        merged.imageURL = primary.imageURL ?? secondary.imageURL
        merged.siteName = primary.siteName ?? secondary.siteName
        merged.author = primary.author ?? secondary.author
        merged.priceAmount = primary.priceAmount ?? secondary.priceAmount
        merged.priceCurrency = primary.priceCurrency ?? secondary.priceCurrency
        merged.brand = primary.brand ?? secondary.brand
        merged.isForSale = primary.isForSale ?? secondary.isForSale
        merged.structured = primary.structured ?? secondary.structured
        merged.url = secondary.url ?? primary.url
        return merged
    }

    private func fetchOEmbed(_ endpoint: URL) async throws -> LinkMetadata {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await load(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try Self.parseOEmbed(data)
    }

    static func parseOEmbed(_ data: Data) throws -> LinkMetadata {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        var metadata = LinkMetadata()
        if let title = json["title"] as? String, !title.isEmpty { metadata.description = title; metadata.title = title }
        metadata.author = json["author_name"] as? String
        metadata.siteName = json["provider_name"] as? String
        if let thumb = json["thumbnail_url"] as? String { metadata.imageURL = URL(string: thumb) }
        return metadata.limited()
    }

    private struct Page {
        /// Where the link ended up, which counts even when the site won't show what's there.
        let end: URL
        let metadata: LinkMetadata?
        /// False if the site is only busy or broken for now.
        var isRefusal = true
    }

    private func fetchPage(_ url: URL) async throws -> Page {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await load(request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        // An address longer than any real one isn't worth keeping.
        let end = http.url.flatMap { $0.absoluteString.utf8.count <= FieldLimit.address ? $0 : nil } ?? url
        let isWall = PostIdentity.isLoginPage(end) && !PostIdentity.isLoginPage(url)
        guard (200..<400).contains(http.statusCode), !isWall else {
            let isTemporary = http.statusCode == 408 || http.statusCode == 429 || http.statusCode >= 500
            return Page(end: end, metadata: nil, isRefusal: !isTemporary)
        }
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let parsed = HTMLMetadataParser.parse(html: html, baseURL: end)
        return Page(end: end, metadata: parsed.withoutSiteTalk(on: SourcePlatform.detect(from: end)))
    }

    static let maximumBytes = 2_000_000

    /// Reads at most `maximumBytes`. A link to a huge file must not exhaust the share extension's small memory limit.
    private func load(_ request: URLRequest) async throws -> (Data, URLResponse) {
        #if canImport(FoundationNetworking)
        let (data, response) = try await session.data(for: request)
        return (Data(data.prefix(Self.maximumBytes)), response)
        #else
        let (bytes, response) = try await session.bytes(for: request)
        if let type = response.mimeType, !type.hasPrefix("text/"), !type.contains("html"), !type.contains("json"), !type.contains("xml") {
            bytes.task.cancel()
            throw URLError(.cannotDecodeContentData)
        }
        var data = Data()
        data.reserveCapacity(min(max(Int(response.expectedContentLength), 0), Self.maximumBytes))
        for try await byte in bytes {
            data.append(byte)
            if data.count >= Self.maximumBytes { bytes.task.cancel(); break }
        }
        return (data, response)
        #endif
    }
}

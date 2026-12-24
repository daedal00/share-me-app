import Foundation

/// Names the post a link points at, so the same reel is recognized however it was shared.
/// Mirrors the server's `CanonicalKey`.
public enum PostIdentity {
    // Whole paths only: anyone can make a page at an address that merely starts like a post, or that
    // carries a post's id somewhere else.
    private static let instagram = Pattern(#"^/(?:[A-Za-z0-9_.]+/)?(p|reel|reels|tv)/([A-Za-z0-9_-]+)(?:/embed(?:/captioned)?)?/?\z"#, [])
    // Followed short links sometimes come back without the name: /@/video/123.
    private static let tiktok = Pattern(#"^/(?:@([A-Za-z0-9_.-]*)/|share/)?(video|photo|v)/([0-9]+)(?:\.html)?/?\z"#, [])
    private static let youtube = Pattern(#"^/(shorts|embed|live)/([A-Za-z0-9_-]+)/?\z"#, [])
    private static let videoID = Pattern(#"^[A-Za-z0-9_-]+\z"#, [])
    private static let tweet = Pattern(#"^/([A-Za-z0-9_]+)/status/([0-9]+)(?:/(?:photo|video)/[0-9]+)?/?\z"#, [])
    private static let pin = Pattern(#"^/pin/(?:[^/]*--)?([0-9]+)(?:/sent)?/?\z"#, [])
    private static let login = Pattern(#"^/(?:accounts/|i/flow/|auth/)?(?:log-?in|sign-?in|sign-?up)(?:[/.]|$)"#)

    public static func key(for url: URL?) -> String? {
        guard let url = url.map(ShareInput.stripTracking), let host = url.host?.lowercased(),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        if let post = post(at: url) { return post.key }

        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let trimmedPath = path.hasSuffix("/") ? String(path.dropLast()) : path
        let kept = query.map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        return "web:\(site)\(trimmedPath)" + (kept.isEmpty ? "" : "?\(kept)")
    }

    /// What every address with the same `key` has in it, in large or small letters, so a library can look for just those. Nil
    /// if there's nothing that surely is.
    public static func commonPart(of url: URL?) -> String? {
        guard let url = url.map(ShareInput.stripTracking), key(for: url) != nil else { return nil }
        if let post = post(at: url) { return post.key.split(separator: ":", maxSplits: 1).last.map(String.init) }
        // Other letters may be written as %20 in one address and as they are in another.
        let isPlain = { (text: Substring) in text.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0) } }
        if let part = url.path.split(separator: "/").filter(isPlain).max(by: { $0.count < $1.count }) { return String(part) }
        guard let host = url.host?.lowercased(), isPlain(host[...]) else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Which post an address is for, and its address written out afresh from the id. Nil if the path isn't exactly a post's.
    private static func post(at url: URL) -> (key: String, address: String)? {
        let path = url.path
        switch SourcePlatform.detect(from: url) {
        case .instagram:
            // The code in /share/reel/… belongs to the share, not the post. Only following it tells which post.
            guard !path.hasPrefix("/share/"), let match = instagram.firstMatch(in: path), let kind = match[1], let id = match[2] else { return nil }
            return ("instagram:\(id)", "https://www.instagram.com/\(kind == "reels" ? "reel" : kind)/\(id)/")
        case .tiktok:
            guard let match = tiktok.firstMatch(in: path), let kind = match[2], let id = match[3] else { return nil }
            return ("tiktok:\(id)", "https://www.tiktok.com/@\(match[1] ?? "")/\(kind == "v" ? "video" : kind)/\(id)")
        case .youtube:
            var kind = "", id: String?
            if url.host?.lowercased() == "youtu.be" {
                id = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            } else if path == "/watch" || path == "/watch/" {
                id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value
            } else if let match = youtube.firstMatch(in: path) {
                kind = match[1] ?? ""
                id = match[2]
            }
            guard let id, videoID.matches(id) else { return nil }
            return ("youtube:\(id)", "https://www.youtube.com/" + (kind == "shorts" ? "shorts/\(id)" : "watch?v=\(id)"))
        case .x:
            guard let match = tweet.firstMatch(in: path), let name = match[1], let id = match[2] else { return nil }
            return ("x:\(id)", "https://x.com/\(name)/status/\(id)")
        case .pinterest:
            guard let id = pin.firstMatch(in: path)?[1] else { return nil }
            return ("pinterest:\(id)", "https://www.pinterest.com/pin/\(id)/")
        case .web, .text: return nil
        }
    }

    /// False for links that have to be followed first, like vm.tiktok.com/… or instagram.com/share/….
    public static func namesPost(_ url: URL?) -> Bool { url.flatMap(postURL) != nil }

    /// The post's own address, without anything that says who shared it. Nil if the link doesn't name a post.
    public static func postURL(_ url: URL) -> URL? {
        guard ShareInput.isWebLink(url) else { return nil }
        return post(at: url).flatMap { URL(string: $0.address) }
    }

    /// The post a link led to, given the address it ended at. A site that wants a login first still says
    /// which post it was asked for. That names the post; it doesn't get past the login.
    static func followed(to end: URL) -> URL? {
        if let post = postURL(end) { return post }
        guard isLoginPage(end),
              let items = URLComponents(url: end, resolvingAgainstBaseURL: false)?.queryItems,
              let next = items.first(where: { ["next", "redirect_url", "redirect_after_login", "continue"].contains($0.name) })?.value,
              let target = URL(string: next, relativeTo: end)?.absoluteURL,
              SourcePlatform.detect(from: target) == SourcePlatform.detect(from: end) else { return nil }
        return postURL(target)
    }

    static func isLoginPage(_ url: URL) -> Bool {
        login.matches(url.path) || url.host?.lowercased().hasPrefix("consent.") == true
    }
}

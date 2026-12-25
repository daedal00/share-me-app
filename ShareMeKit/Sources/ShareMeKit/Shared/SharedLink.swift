import Foundation

/// A link before others get it: without what lets someone in or says who shared it.
enum SharedLink {
    private static let tracking: Set<String> = ["gclid", "gbraid", "wbraid", "dclid", "msclkid", "yclid", "twclid", "ttclid", "mc_cid", "mc_eid", "mkt_tok", "_ga", "_gl",
                                                "_hsenc", "_hsmi", "vero_id", "oly_enc_id", "ref_src", "ref_url", "mibextid", "rdid", "xmt", "usp"]
    /// Whole words of a name: `auth` and `x-auth`, but not `author`.
    private static let secrets: Set<String> = ["key", "apikey", "token", "auth", "authorization", "oauth", "jwt", "password", "passwd", "passcode", "pass", "pwd", "pw", "secret",
                                               "session", "sess", "sig", "signature", "credential", "credentials", "otp", "csrf", "xsrf"]
    /// Written in one word with something else, like `accesstoken` or `sessionid`.
    private static let secretEnds = ["token", "password", "secret", "apikey", "authkey", "accesskey", "signature", "sessionid", "sessid"]
    /// Often fine, and sometimes personal.
    private static let doubtful: Set<String> = ["code", "sid", "pin", "hash", "ticket", "invite", "invitation", "email", "mail", "user", "userid", "uid", "phone", "booking",
                                                "order", "orderid", "confirmation", "reservation", "guest", "account", "member", "resourcekey", "magic"]
    /// What follows these in an address belongs to one person, or lets them in.
    private static let doubtfulPaths: Set<String> = ["reset", "verify", "confirm", "confirmation", "token", "invite", "invitation", "magic", "login", "signin", "auth", "session", "unsubscribe",
                                                     "manage", "booking", "bookings", "reservation", "reservations", "order", "orders", "account", "ticket", "tickets", "invoice", "invoices"]

    /// Only these exact hosts, so one that merely looks like them gets nothing.
    private static let googleHosts: Set<String> = ["google.com", "www.google.com", "maps.google.com"], appleMapsHosts: Set<String> = ["maps.apple.com", "maps.apple"]
    private static let redditHosts: Set<String> = ["reddit.com", "www.reddit.com", "old.reddit.com"]
    /// A place or a destination by these names is where someone lives or is.
    private static let ownPlaces: Set<String> = ["home", "my home", "work", "my location", "current location"]

    /// Nil if it can't be taken apart, because then nobody knows what's in it.
    static func cleaned(_ url: URL, depth: Int = 0) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        (parts.user, parts.password) = (nil, nil)
        parts.percentEncodedQuery = parts.percentEncodedQuery.flatMap { cleaned($0, depth) }
        // Some sites put the same things after the #.
        parts.percentEncodedFragment = parts.percentEncodedFragment.flatMap { cleaned(fragment: $0, depth) }
        // Written behind the page by some servers: `/cart;jsessionid=…`.
        parts.percentEncodedPath = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).map(withoutSession).joined(separator: "/")
        return parts.url
    }

    /// Everything that stays is left as it's written, so the link goes on working.
    private static func cleaned(_ query: String, _ depth: Int) -> String? {
        let kept = query.split(separator: "&").compactMap { item -> String? in
            if let equals = item.firstIndex(of: "="), isDropped(String(item[..<equals])) { return nil }
            // Some servers take ; for &.
            let parts = item.split(separator: ";")
            let safe = parts.compactMap { cleaned(part: $0, depth) }
            return safe == parts.map(String.init) ? String(item) : safe.isEmpty ? nil : safe.joined(separator: ";")
        }
        return kept.isEmpty ? nil : kept.joined(separator: "&")
    }

    private static func cleaned(part: Substring, _ depth: Int) -> String? {
        guard let equals = part.firstIndex(of: "=") else { return String(part) }
        if isDropped(String(part[..<equals])) { return nil }
        // A link in a link.
        guard depth < 3, let text = part[part.index(after: equals)...].removingPercentEncoding, let link = URL(string: text), ShareInput.isWebLink(link) else { return String(part) }
        guard let safe = cleaned(link, depth: depth + 1) else { return nil }
        return safe == link ? String(part) : part[...equals] + (safe.absoluteString.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "")
    }

    private static func isDropped(_ name: String) -> Bool { isSecret(name) || isTracking(name) }

    /// `auth=…`, or `/path?auth=…` in apps that keep their own addresses there.
    private static func cleaned(fragment: String, _ depth: Int) -> String? {
        guard fragment.contains("=") else { return fragment }
        guard let mark = fragment.lastIndex(of: "?") else { return cleaned(fragment, depth) }
        let start = String(fragment[..<mark])
        return (start.contains("=") ? cleaned(fragment: start, depth) ?? "" : start) + (cleaned(String(fragment[fragment.index(after: mark)...]), depth).map { "?" + $0 } ?? "")
    }

    private static func withoutSession(_ piece: Substring) -> Substring {
        let parts = piece.replacingOccurrences(of: "%3B", with: ";", options: .caseInsensitive).split(separator: ";", omittingEmptySubsequences: false)
        let kept = parts.enumerated().filter { index, part in
            guard index > 0, let equals = part.firstIndex(of: "=") else { return true }
            let name = String(part[..<equals])
            return !isSecret(name) && name.lowercased() != "sid"
        }
        return kept.count == parts.count ? piece : Substring(kept.map(\.element).joined(separator: ";"))
    }

    /// Whether something in it may be meant for one person only. The person looks at those links before they go.
    static func isDoubtful(_ url: URL, depth: Int = 0) -> Bool {
        guard !PostIdentity.namesPost(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: ";", with: "&")
        if isAboutSomeone(parts) { return true }
        parts = withoutPublicIDs(parts)
        if isDoubtful(path: parts.path) || parts.fragment.map({ $0.contains("/") && isDoubtful(path: $0) }) == true { return true }
        for item in parts.queryItems ?? [] {
            let value = item.value ?? ""
            // Without a value, the name may be the secret itself.
            if !words(item.name).isDisjoint(with: doubtful) || looksRandom(value) || item.value == nil && looksRandom(item.name) || value.contains("@") { return true }
            if depth < 3, let link = URL(string: value), ShareInput.isWebLink(link), isDoubtful(link, depth: depth + 1) { return true }
        }
        return parts.fragment.map { looksRandom($0) || $0.contains("@") } ?? false
    }

    private static func isMap(_ parts: URLComponents) -> Bool {
        let host = parts.host?.lowercased() ?? ""
        return appleMapsHosts.contains(host) || host == "maps.google.com" || googleHosts.contains(host) && (parts.path == "/maps" || parts.path.hasPrefix("/maps/"))
    }

    /// A map link to someone's home, from where they are, or following them.
    private static func isAboutSomeone(_ parts: URLComponents) -> Bool {
        guard isMap(parts) else { return false }
        let path = parts.path.split(separator: "/").map { $0.lowercased() }
        let items = parts.queryItems ?? []
        if path.contains(where: ["dir", "directions", "location-sharing"].contains) || items.contains(where: { $0.name.lowercased() == "saddr" }) { return true }
        return (path + items.compactMap(\.value)).contains { ownPlaces.contains($0.replacingOccurrences(of: "+", with: " ").lowercased()) }
    }

    /// Without what a public map or Reddit writes into a link that looks random, but only names a place or says who shared a post.
    private static func withoutPublicIDs(_ link: URLComponents) -> URLComponents {
        var parts = link
        let host = parts.host?.lowercased() ?? "", path = parts.path.split(separator: "/")
        var names: Set<String> = []
        if redditHosts.contains(host) { names = ["share_id"] }
        if appleMapsHosts.contains(host) {
            names = ["place-id", "auid"]
            if path.count == 2 && path[0] == "p" { parts.path = "/" }
        }
        if host == "maps.app.goo.gl" && path.count == 1 { parts.path = "/" }
        if isMap(parts) && googleHosts.contains(host) && path.starts(with: ["maps", "place"]) {
            names = ["g_ep"]
            // As it's written, because an encoded slash belongs to it.
            parts.percentEncodedPath = parts.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).filter { !$0.hasPrefix("data=") }.joined(separator: "/")
        }
        if let items = parts.queryItems, !names.isEmpty { parts.queryItems = items.filter { !names.contains($0.name) } }
        return parts
    }

    /// Whether the page was opened with a key, which may make what it says only this person's.
    static func opensWithSecret(_ url: URL, depth: Int = 0) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return true }
        if parts.user != nil || parts.password != nil || parts.percentEncodedPath.split(separator: "/").contains(where: { withoutSession($0) != $0 }) { return true }
        for text in [parts.percentEncodedQuery, parts.percentEncodedFragment].compactMap({ $0 }) {
            for item in text.split(whereSeparator: { $0 == "&" || $0 == "?" }) {
                // By the same names as what's taken out, before and after any ;.
                for part in [item] + item.split(separator: ";") {
                    guard let equals = part.firstIndex(of: "=") else { continue }
                    if isSecret(String(part[..<equals])) { return true }
                    if depth < 3, let value = part[part.index(after: equals)...].removingPercentEncoding, let link = URL(string: value), ShareInput.isWebLink(link), opensWithSecret(link, depth: depth + 1) { return true }
                }
            }
        }
        return false
    }

    private static func isDoubtful(path: String) -> Bool {
        let path = path.split(whereSeparator: { $0 == "/" || $0 == "?" }).map(String.init)
        // An e-mail address, not a profile like `/@name`.
        return path.enumerated().contains { index, piece in
            looksRandom(piece) || piece.dropFirst().contains("@") || (index > 0 && !words(path[index - 1]).isDisjoint(with: doubtfulPaths))
        }
    }

    private static func isTracking(_ name: String) -> Bool { name.lowercased().hasPrefix("utm_") || tracking.contains(name.lowercased()) }

    private static func isSecret(_ name: String) -> Bool {
        let name = (name.removingPercentEncoding ?? name)
        // This one only opens a file for those who have its link anyway.
        guard name.lowercased() != "resourcekey" else { return false }
        return !words(name).isDisjoint(with: secrets) || secretEnds.contains(where: words(name, inParts: false).joined().hasSuffix)
    }

    /// `X-Amz-Signature`, `accessToken` and `user[key]` in words.
    private static func words(_ name: String, inParts: Bool = true) -> Set<String> {
        var words = [""], wasSmall = false
        for letter in name {
            if !letter.isLetter && !letter.isNumber { if inParts { words.append("") } } else {
                if inParts, letter.isUppercase, wasSmall { words.append("") }
                words[words.count - 1].append(contentsOf: letter.lowercased())
            }
            wasSmall = letter.isLowercase
        }
        return Set(words.filter { !$0.isEmpty })
    }

    /// Long, and not made of words: `b7Qx9…`, or an ID in groups of digits and letters.
    private static func looksRandom(_ text: String) -> Bool {
        let pieces = text.split { !$0.isLetter && !$0.isNumber }
        func isMixed(_ piece: Substring) -> Bool {
            piece.contains(where: \.isNumber) && piece.contains(where: \.isLetter) || (piece.dropFirst().contains(where: \.isUppercase) && piece.contains(where: \.isLowercase))
        }
        return pieces.contains { $0.count >= 16 && isMixed($0) || $0.count >= 30 } || pieces.filter { $0.count >= 4 && isMixed($0) }.reduce(0) { $0 + $1.count } >= 20
    }

    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
}

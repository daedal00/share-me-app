import Foundation

/// What to call a save, and whether anybody knows yet. "Instagram reel" is what's left when neither the page nor the
/// words that came with it say more. Then the person is asked.
public enum SaveName {
    /// Nothing said what it is: "Reel from Instagram", "example.com", "Untitled idea" or "Picture".
    public static func isMissing(in item: ParsedItem) -> Bool {
        isMadeUp(item) || DailyPick.isUnnamedPicture(title: item.title, text: item.rawText)
            || ItemCategory.allCases.contains { item.title == untitled($0) }
    }

    /// What someone typed, on one line. Nil if it's nothing.
    public static func typed(_ text: String) -> String? {
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name.isEmpty ? nil : TextTools.truncated(name, limit: 200)
    }

    static func untitled(_ category: ItemCategory) -> String { "Untitled \(category.displayName.lowercased())" }

    /// "Recipe from Instagram" or "example.com": made up because there was nothing to go on.
    static func isMadeUp(_ item: ParsedItem) -> Bool {
        let host = item.sourceURL?.host?.replacingOccurrences(of: "www.", with: "")
        return item.title == host || placeholder.matches(item.title) && item.title.hasSuffix(" from \(item.platform.displayName)")
    }

    /// "Video by @mina": something to go by, but still only a link.
    public static func saysOnlyWho(_ item: ParsedItem) -> Bool { item.platform != .web && byline.matches(item.title) }

    private static let byline = Pattern(#"^(?:recipe|reel|story|video|pin|post) by \S"#)
    private static let placeholder = Pattern(#"^(?:recipe|place|shopping|trip|idea|reel|story|video|pin|post) from \S+$"#)

    /// Who posted it, where the link says so: "@mina" in tiktok.com/@mina/video/1.
    static func author(in url: URL?, on platform: SourcePlatform) -> String? {
        guard let url, PostIdentity.namesPost(url), let first = url.path.split(separator: "/").first.map(String.init) else { return nil }
        let name: String
        switch platform {
        case .tiktok where first.hasPrefix("@"): name = String(first.dropFirst())
        case .instagram where !["p", "reel", "reels", "tv", "stories", "share"].contains(first): name = first
        case .x where first != "i": name = first
        default: return nil
        }
        return handle.matches(name) ? "@\(name)" : nil
    }

    private static let handle = Pattern(#"^[a-z0-9._]{2,30}$"#)
}

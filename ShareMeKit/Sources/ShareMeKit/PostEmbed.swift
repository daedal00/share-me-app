import Foundation

/// The platforms' own embeddable players, so a post can be seen without leaving the app.
/// Nothing is downloaded or re-hosted: the platform serves it, credits its creator and counts the view.
public struct PostEmbed: Equatable, Sendable {
    public let url: URL
    public let platform: SourcePlatform
    /// Width over height.
    public let aspectRatio: Double
    /// False when it could be a photo.
    public let isVideo: Bool
    private let id: String

    public init?(for link: URL?) {
        guard let link, let key = PostIdentity.key(for: link) else { return nil }
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        // Only plain identifiers reach the address: nothing else from the link is carried over.
        guard parts.count == 2, !parts[1].isEmpty, parts[1].count <= 64,
              parts[1].unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "-" || $0 == "_") })
        else { return nil }
        let id = parts[1]
        let address: String
        switch parts[0] {
        case "instagram":
            address = "https://www.instagram.com/p/\(id)/embed/"
            (platform, isVideo, aspectRatio) = (.instagram, link.path.contains("/reel"), 0.56)
        case "tiktok":
            address = "https://www.tiktok.com/player/v1/\(id)?autoplay=1&rel=0"
            (platform, isVideo, aspectRatio) = (.tiktok, true, 0.5625)
        case "youtube":
            address = "https://www.youtube-nocookie.com/embed/\(id)?playsinline=1&autoplay=1&rel=0"
            let isShort = link.path.hasPrefix("/shorts/")
            (platform, isVideo, aspectRatio) = (.youtube, true, isShort ? 0.5625 : 16.0 / 9.0)
        default: return nil
        }
        guard let url = URL(string: address) else { return nil }
        self.url = url
        self.id = id
    }

    /// Whether the player may navigate here. Everything else opens outside, so the app never turns into a browser.
    public func isOwnPage(_ other: URL) -> Bool {
        let parts = other.path.split(separator: "/").map(String.init)
        // Instagram may move between /p/ and /reel/, but it's always this post's embed.
        return other.scheme == "https" && other.host == url.host && parts.contains(id) && (parts.contains("embed") || parts.contains("player"))
    }
}

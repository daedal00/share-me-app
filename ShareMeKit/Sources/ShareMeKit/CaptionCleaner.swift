import Foundation

/// Turns platform-decorated preview text into the creator's actual caption.
enum CaptionCleaner {
    // `1,234 likes, 56 comments - chef.anna on March 3, 2024: "caption". `
    private static let instagramDescription = Pattern(
        #"^\s*[\d.,]+[KkMm]?\s+likes?,\s*[\d.,]+[KkMm]?\s+comments?\s*[-–]\s*([\w.]+)\s+on\s+[^:]{3,40}:\s*["“]([\s\S]*?)["”]\s*\.?\s*$"#)
    // `chef.anna on Instagram: "caption"`
    private static let instagramTitle = Pattern(#"^\s*(.{1,60}?)\s+on Instagram:\s*["“]([\s\S]*?)["”]\s*\.?\s*$"#)
    // `Caption | TikTok` and `Name (@handle) on TikTok`
    private static let tiktokSuffix = Pattern(#"\s*\|\s*TikTok\s*$"#)
    private static let youtubeSuffix = Pattern(#"\s*-\s*YouTube\s*$"#)

    struct Result {
        var caption: String
        var author: String?
    }

    static func clean(_ text: String) -> Result {
        let text = TextTools.trimmed(TextTools.calmed(text))
        if let groups = instagramDescription.firstMatch(in: text), let caption = groups[2] {
            return Result(caption: TextTools.trimmed(caption), author: groups[1])
        }
        if let groups = instagramTitle.firstMatch(in: text), let caption = groups[2] {
            return Result(caption: TextTools.trimmed(caption), author: groups[1])
        }
        var caption = tiktokSuffix.replacing(in: text, with: "")
        caption = youtubeSuffix.replacing(in: caption, with: "")
        return Result(caption: TextTools.trimmed(caption), author: nil)
    }

    // Kept in step with the server's `siteSlogans`.
    private static let siteSlogans = [
        "share your videos with friends, family, and the world", "enjoy the videos and music you love",
        "create an account or log in to instagram", "welcome back to instagram",
        "tiktok - trends start here", "tiktok - make your day", "log in or sign up for an account on tiktok",
        "log in to tiktok", "discover recipes, home ideas, style inspiration",
        "from breaking news and entertainment to sports and politics", "log in to x to see",
    ]

    /// What a site says about itself when it won't show the post, which isn't anything the creator wrote.
    static func isSiteSlogan(_ text: String) -> Bool {
        let lower = text.lowercased()
        return siteSlogans.contains { lower.hasPrefix($0) }
    }

    private static let callToAction = Pattern(#"^(?:save (?:for later|(?:this|it)(?:\s?[!.,]|$|\s(?:post|reel|video|recipe|one|now|so|if|itinerary|list|for (?:later|your|when|the next))\b))|(?:follow|subscribe)(?:\s?[!.,]|$|\s(?:@|(?:me|us|along|my|our|for|to)\b))|comment\s(?:["“'‘]|(?:below|for|if|with|the word)\b|(?-i:\p{Lu}{3,}))|(?:like|share|tag|send) (?:this|a friend|someone|your|and|if)\b|(?:let me know|link in (?:my )?bio|dm me|full recipe|get the (?:full )?recipe|what should i make|turn on (?:post )?notifications|don['’]t forget to (?:save|follow|like))\b)"#)
    private static let shareMessage = Pattern(#"^(?:check (?:this )?out|check out|watch|look at) (?:this|[\p{L}\p{N}@._ ]{1,40}['’]s?) (?:video|reel|post|tiktok|pin)\b[\s!.:]*$"#)

    /// "Save this for later!", "Comment RECIPE and I'll send it": asks for something and says nothing about the post.
    static func isCallToAction(_ line: String) -> Bool { callToAction.matches(TextTools.removingEmoji(line)) }

    /// What an app writes for the person sharing: "Check out this video!"
    static func isShareMessage(_ line: String) -> Bool { shareMessage.matches(TextTools.removingEmoji(line)) }

    /// Titles like "Watch this video on TikTok" or a bare site name carry no information.
    static func isGenericTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        let generic = ["instagram", "tiktok", "youtube", "- youtube", "tiktok - make your day", "watch this video",
                       "pinterest", "x", "twitter", "reel", "video", "x. it’s what’s happening / x",
                       "just a moment...", "access denied", "security check", "before you continue to youtube"]
        return generic.contains(lower) || lower.hasPrefix("instagram ") || lower.hasPrefix("tiktok -")
            || lower.hasPrefix("create an account or log in") || lower.hasPrefix("page not found")
            || loginTitle.matches(title)
    }

    // "Log in | TikTok", "Login • Instagram", "Sign up to see more", but not "How to unclog in minutes".
    private static let loginTitle = Pattern(
        #"^(?:log ?in(?:to)?|sign ?in|sign ?up)(?:$|\s*[•·|–-]|\s+(?:to|or|for|with|on|instagram|tiktok)\b)|[•·|–-]\s*(?:log ?in|sign ?in|sign ?up)(?: or (?:log ?in|sign ?up))?\s*$"#)
}

extension LinkMetadata {
    /// Leaves out what the site said about itself. Without this a login page would be saved as if its
    /// slogan were the caption and its logo the picture.
    func withoutSiteTalk(on platform: SourcePlatform) -> LinkMetadata {
        var result = self
        if let text = description, CaptionCleaner.isSiteSlogan(text) { result.description = nil }
        guard platform != .web, platform != .text else { return result }
        if let text = title, CaptionCleaner.isGenericTitle(text) { result.title = nil }
        let saysNothing = result.title == nil && result.description == nil && structured == nil
        if saysNothing, title != nil || description != nil { result.imageURL = nil }
        return result
    }
}

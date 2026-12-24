import Foundation

/// What arrived through the share sheet (or was pasted in the app).
public struct ShareInput: Codable, Hashable, Sendable {
    public var url: URL?
    public var text: String?
    /// Where the text comes from. Nil is the person.
    public var origin: WordsOrigin?

    public init(url: URL? = nil, text: String? = nil, origin: WordsOrigin? = nil) {
        self.url = url
        self.text = text
        self.origin = origin
    }

    /// Share payloads are messy: TikTok sends "caption https://…", Safari sends a URL, Notes sends text.
    /// This finds the link inside text when no explicit URL was given.
    ///
    /// Only web links survive, so a crafted share can't make the app open `tel:` or a custom scheme later,
    /// and very long text or gaps are cut to what a caption could reasonably have.
    public func normalized() -> ShareInput {
        var result = self
        if let url = result.url, !Self.isWebLink(url) { result.url = nil }
        // Bytes first: counting the characters of something huge is slow.
        result.text = result.text.map { String(TextTools.tidied($0, maximumBytes: FieldLimit.sharedText).prefix(Self.maximumText)) }
        let text = result.text
        if result.url == nil, let text, let found = ShareInput.firstURL(in: text) {
            result.url = found
            let remainder = TextTools.trimmed(text.replacingOccurrences(of: found.absoluteString, with: ""))
            result.text = remainder.isEmpty ? nil : remainder
        }
        if let text = result.text, let url = result.url, TextTools.trimmed(text) == url.absoluteString {
            result.text = nil
        }
        if let url = result.url { result.url = ShareInput.stripTracking(url) }
        return result
    }

    static let maximumText = 20_000

    static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), url.host?.isEmpty == false else { return false }
        return scheme == "https" || scheme == "http"
    }

    static func firstURL(in text: String) -> URL? {
        let pattern = Pattern(#"https?://[^\s<>"'）)]+"#)
        guard let match = pattern.firstMatch(in: text)?[0] else { return nil }
        return URL(string: match.trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?")))
    }

    static func stripTracking(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), let items = components.percentEncodedQueryItems else { return url }
        let tracking: Set<String> = ["igsh", "igshid", "utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term",
                                     "si", "fbclid", "_r", "_t", "is_from_webapp", "sender_device", "share_app_id", "feature"]
        let kept = items.filter { !tracking.contains($0.name.lowercased()) }
        guard kept.count < items.count else { return url }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.url ?? url
    }
}

/// Turns a share into a categorized, structured item.
public struct ExtractionPipeline: Sendable {
    private let fetcher: MetadataFetching?

    public init(fetcher: MetadataFetching? = MetadataFetcher()) {
        self.fetcher = fetcher
    }

    public func extract(_ input: ShareInput, categoryOverride: ItemCategory? = nil) async -> ParsedItem {
        await read(input, categoryOverride: categoryOverride).item
    }

    /// Like `extract`, and also says whether the link could be read, so it can be tried again if not.
    public func read(_ input: ShareInput, categoryOverride: ItemCategory? = nil) async -> Reading {
        let input = input.withoutInviteSecret.normalized()
        var metadata: LinkMetadata?
        var isRefused = false
        if let url = input.url, let fetcher {
            do { metadata = try await fetcher.fetchMetadata(for: url) } catch { isRefused = error is LinkRefused }
        }
        return Reading(item: ExtractionPipeline.parse(input: input, metadata: metadata, categoryOverride: categoryOverride),
                       metadata: metadata, reachedLink: input.url == nil || metadata != nil, isRefused: isRefused)
    }

    /// Pure, offline step: everything after the network.
    public static func parse(input rawInput: ShareInput, metadata: LinkMetadata?, categoryOverride: ItemCategory? = nil) -> ParsedItem {
        let input = rawInput.withoutInviteSecret.normalized()
        let url = metadata?.url ?? input.url
        // A short link is kept as the post it led to, so it plays here and the next share of it is recognized.
        let link = PostIdentity.namesPost(input.url) ? input.url : url.flatMap(PostIdentity.postURL) ?? input.url
        let platform = SourcePlatform.detect(from: link ?? url)
        let metadata = metadata?.withoutSiteTalk(on: platform)

        // Assemble the best caption: shared text + page description (deduplicated).
        let described = metadata?.description.map(CaptionCleaner.clean)
        let titled = metadata?.title.map(CaptionCleaner.clean)
        let fromPage = joined([described?.caption, titled?.caption])
        let captionParts = joined([input.text, described?.caption, titled?.caption])
        let caption = TextTools.calmed(captionParts.joined(separator: "\n\n"))
        // What the person brought is the page's after all if the page says the same.
        let isFromPage = input.origin == .page || captionParts.allSatisfy(fromPage.contains)
        let author = (described?.author ?? titled?.author ?? metadata?.author)
            .map { $0.hasPrefix("@") || platform == .web || $0.contains(" ") ? $0 : "@\($0)" }

        let classificationText = [caption, metadata?.siteName ?? ""].joined(separator: "\n")
        let category = categoryOverride
            ?? Classifier.classify(text: classificationText, url: url, structured: metadata?.structured, isForSale: metadata?.isForSale == true)

        var details = ItemDetails()
        switch category {
        case .recipe:
            var recipe = metadata?.structured?.recipe ?? RecipeDetails()
            if recipe.isEmpty {
                recipe = RecipeParser.parse(caption)
            } else {
                // Fill time/servings from the caption when the page didn't say.
                let fromCaption = RecipeParser.parse(caption)
                recipe.servings = recipe.servings ?? fromCaption.servings
                recipe.totalTime = recipe.totalTime ?? fromCaption.totalTime
            }
            details.recipe = recipe
        case .place:
            var place = metadata?.structured?.place ?? PlaceDetails()
            let parsed = PlaceParser.parse(text: caption, url: url, title: metadata?.title)
            place.name = place.name ?? parsed.name
            place.address = place.address ?? parsed.address
            place.city = place.city ?? parsed.city
            place.kind = place.kind ?? parsed.kind
            place.latitude = place.latitude ?? parsed.latitude
            place.longitude = place.longitude ?? parsed.longitude
            details.place = place
        case .product:
            details.product = ProductParser.parse(text: caption, url: url, metadata: metadata)
        case .trip:
            details.trip = TripParser.parse(caption)
        case .idea:
            break
        }

        let title = makeTitle(category: category, caption: caption, metadata: metadata, details: details,
                              url: platform == .web ? url : link ?? url, platform: platform, author: author)
        let summary = makeSummary(caption: caption, title: title, category: category, recipe: details.recipe)

        return ParsedItem(
            category: category,
            title: title,
            summary: summary,
            imageURL: metadata?.imageURL,
            author: author,
            platform: platform,
            sourceURL: link ?? url,
            rawText: caption,
            details: details,
            origin: input.origin == .picture ? .picture : isFromPage ? .page : nil,
            pageTitle: metadata.map { isFromPage ? title : makeTitle(category: .idea, caption: fromPage.joined(separator: "\n\n"), metadata: $0, details: .empty, url: platform == .web ? url : link ?? url, platform: platform) }
        )
    }

    /// Without what's also in another one.
    private static func joined(_ texts: [String?]) -> [String] {
        var parts: [String] = []
        for text in texts.compactMap({ $0.map(TextTools.trimmed) }) where !text.isEmpty {
            if parts.contains(where: { TextTools.contains($0, text) }) { continue }
            parts.removeAll { TextTools.contains(text, $0) }
            parts.append(text)
        }
        return parts
    }

    static func makeTitle(category: ItemCategory, caption: String, metadata: LinkMetadata?, details: ItemDetails,
                          url: URL?, platform: SourcePlatform, author: String? = nil) -> String {
        if category == .recipe, let name = metadata?.structured?.recipeName { return name }
        if category == .product, let name = metadata?.structured?.productName { return TextTools.truncated(name, limit: 70) }
        if category == .place, let name = details.place?.name, !name.isEmpty { return name }

        // Web pages and YouTube videos have a good title; other posts don't (it's "user on Instagram: …").
        if platform == .web || platform == .youtube, let title = metadata?.title.map({ CaptionCleaner.clean($0).caption }),
           title.count > 1, !CaptionCleaner.isGenericTitle(title) {
            let cleaned = platform == .web ? title.components(separatedBy: " | ").first ?? title : TextTools.removingEmoji(TextTools.removingHashtags(title))
            if !TextTools.trimmed(cleaned).isEmpty { return TextTools.truncated(TextTools.trimmed(cleaned), limit: 80) }
        }

        for line in category == .recipe ? RecipeParser.lines(caption).filter({ !$0.isListed }).map(\.raw) : TextTools.lines(caption) {
            if TextTools.isTagLine(line) || CaptionCleaner.isCallToAction(line) { continue }
            var source = withoutLinks(TextTools.removingHashtags(line))
            if CaptionCleaner.isShareMessage(source) { continue }
            // Captions read "Dish name 🍝 rest of the sentence": the part before the emoji is the title.
            if let emoji = source.unicodeScalars.firstIndex(where: { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x238C) }) {
                let head = TextTools.trimmed(String(source.unicodeScalars[..<emoji]))
                if head.count >= 10 { source = head }
            }
            var candidate = TextTools.removingEmoji(source)
            candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: ":-–— "))
            // Three letters say little in English, but "떡볶이" is a whole dish.
            if candidate.count < (candidate.unicodeScalars.allSatisfy(\.isASCII) ? 4 : 2) || RecipeParser.isHeading(candidate) { continue }
            if category == .recipe, RecipeParser.looksLikeIngredient(candidate) { continue }
            // Prefer the first sentence of long lines.
            if candidate.count > 70, let end = candidate.range(of: #"[.!?](?!\d)"#, options: .regularExpression)?.lowerBound,
               candidate.distance(from: candidate.startIndex, to: end) >= 12 {
                candidate = String(candidate[...end]).trimmingCharacters(in: CharacterSet(charactersIn: "."))
            }
            return TextTools.truncated(candidate, limit: 70)
        }

        if let title = metadata?.title, !CaptionCleaner.isGenericTitle(title) {
            return TextTools.truncated(TextTools.removingEmoji(title), limit: 70)
        }
        if category == .recipe, let ingredients = details.recipe?.ingredients, let name = RecipeParser.dishName(from: ingredients) {
            return name
        }
        if let host = url?.host {
            if platform == .web || platform == .text { return host.replacingOccurrences(of: "www.", with: "") }
            // Whose it is says more than where it was.
            if let author = author.map(TextTools.trimmed).flatMap({ $0.isEmpty ? nil : $0 }) ?? SaveName.author(in: url, on: platform) {
                return TextTools.truncated("\(category == .recipe ? "Recipe" : kind(of: url, on: platform)) by \(author)", limit: 70)
            }
            return "\(category == .idea ? kind(of: url, on: platform) : category.displayName) from \(platform.displayName)"
        }
        return SaveName.untitled(category)
    }

    /// What to call a save before anything is known about it: "Reel from Instagram", or "Video by @mina" if the link says so.
    public static func placeholderTitle(for url: URL) -> String {
        makeTitle(category: .idea, caption: "", metadata: nil, details: ItemDetails(), url: url, platform: SourcePlatform.detect(from: url))
    }

    /// "Reel", "Video", "Post" and so on.
    static func kind(of url: URL?, on platform: SourcePlatform) -> String {
        let path = url?.path ?? ""
        switch platform {
        case .instagram where path.contains("/reel"): return "Reel"
        case .instagram where path.hasPrefix("/stories/"): return "Story"
        case .instagram where path.contains("/tv/"), .tiktok where path.contains("/video/"), .youtube: return "Video"
        case .pinterest: return "Pin"
        default: return "Post"
        }
    }

    /// The caption's own words, minus the parts shown elsewhere (ingredients, steps, pins, tags).
    static func makeSummary(caption: String, title: String, category: ItemCategory, recipe: RecipeDetails?) -> String? {
        // A list of places has no other spot to show their names.
        let keepsPins = category == .place && PlaceParser.isList(caption)
        let shown = Set(((recipe?.ingredients ?? []) + (recipe?.steps ?? [])).map { $0.lowercased() })
        var kept: [String] = []
        for raw in recipe == nil ? TextTools.lines(caption) : RecipeParser.lines(caption).filter({ !$0.isListed }).map(\.raw) {
            if RecipeParser.isHeading(raw) { break }
            if TextTools.isTagLine(raw) || RecipeParser.looksLikeIngredient(raw) || RecipeParser.looksLikeStep(raw) { continue }
            if recipe != nil, RecipeParser.isDetail(raw) { continue }
            if CaptionCleaner.isCallToAction(raw) || shown.contains(TextTools.removingEmoji(raw).lowercased()) { continue }
            var line = raw
            if !keepsPins, let pin = line.range(of: "📍") { line = String(line[..<pin.lowerBound]) }
            line = withoutLinks(TextTools.trimmed(TextTools.removingHashtags(line)))
            let plain = TextTools.removingEmoji(line)
            if plain.count < 4 || plain == title || CaptionCleaner.isShareMessage(line) { continue }
            if plain.hasPrefix(title) {
                line = String(plain.dropFirst(title.count).drop { " .!?,:;-–—".contains($0) })
                if line.count < 8 { continue }
            }
            kept.append(line)
            if kept.joined(separator: " ").count > 220 { break }
        }
        let summary = TextTools.trimmed(kept.joined(separator: " "))
        return summary.isEmpty ? nil : TextTools.truncated(summary, limit: 220)
    }

    private static let link = Pattern(#"https?://\S+"#)

    private static func withoutLinks(_ text: String) -> String { TextTools.trimmed(link.replacing(in: text, with: "")) }
}

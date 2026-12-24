import Foundation
import ShareMeKit

/// Everything a card needs that would otherwise be decoded and worked out again each time it's drawn.
@MainActor
final class Digest {
    let details: ItemDetails
    let glance: Glance
    let subtitle: String
    let dinnerFit: DinnerFit

    private struct Key: Equatable {
        let details: Data?
        let title, category, platform, raw: String
        let author, source, note: String?
    }

    private static var known: [UUID: (key: Key, digest: Digest)] = [:]

    static func of(_ item: Item) -> Digest {
        // Whether there's any text matters, not what it says.
        let hasText = item.rawText.contains { !$0.isWhitespace }
        let key = Key(details: item.detailsData, title: item.title, category: item.categoryRaw, platform: item.platformRaw, raw: hasText ? "text" : "",
                      author: item.author, source: item.sourceURLString, note: item.note)
        if let entry = known[item.id], entry.key == key { return entry.digest }
        let digest = Digest(item)
        known[item.id] = (key, digest)
        return digest
    }

    private init(_ item: Item) {
        let parsed = item.parsed
        details = parsed.details
        glance = Glance(parsed, note: item.note)
        subtitle = item.subtitle
        dinnerFit = DinnerFit(title: parsed.title, ingredientCount: parsed.details.recipe?.ingredients.count ?? 0)
    }
}

@MainActor
extension Item {
    var digest: Digest { Digest.of(self) }

    /// Only a link came, and there's nothing else to show yet.
    var isLinkOnly: Bool { status != .pending && digest.glance.isLinkOnly }

    var missingPart: String { category.missingPart }

    /// Why there's less here than there could be, when the link couldn't be read.
    var readProblem: String? {
        guard status == .failed else { return nil }
        return ReadRetry.hasGivenUp(failures: readFailures) ? "Couldn’t read this post. To try once more, choose Read Again."
            : "Couldn’t reach this post. \(AppInfo.name) will try again."
    }

    /// Instagram gives us a post's words without its link at times. The person can still get back to it there.
    var lacksLink: Bool { platform == .instagram && sourceURL == nil && status != .pending }
}

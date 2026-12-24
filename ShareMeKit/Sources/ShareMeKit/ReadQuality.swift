import Foundation

/// How well a share was understood using rules alone. This is what keeps AI out of the common case:
/// only `.thin` items are worth a model's time.
public enum ReadQuality: Equatable, Sendable {
    /// The details that make the item useful are there.
    case complete
    /// There is text to work with, but the rules didn't get the details out of it.
    case thin
    /// There isn't enough text for anything, a model included, to extract from.
    case nothingToRead

    static let minimumText = 40

    public static func assess(_ item: ParsedItem) -> ReadQuality {
        if hasEssentials(item) { return .complete }
        return item.rawText.count >= minimumText ? .thin : .nothingToRead
    }

    /// The site didn't pass on the words, so the person is the only one who can: by pasting the caption or
    /// choosing a screenshot of it.
    public static func needsCaption(_ item: ParsedItem) -> Bool {
        guard item.sourceURL != nil || item.platform != .text else { return false }
        if TextTools.trimmed(item.rawText).isEmpty { return item.category == .idea || !hasEssentials(item) }
        return assess(item) == .nothingToRead
    }

    private static func hasEssentials(_ item: ParsedItem) -> Bool {
        switch item.category {
        case .recipe: return (item.details.recipe?.ingredients.count ?? 0) >= 2
        case .place: return item.details.place?.name != nil
        case .trip: return (item.details.trip?.stops.count ?? 0) >= 2
        case .product: return item.details.product?.price != nil
        case .idea:
            // Most ideas are just that. Look closer only when something else nearly matched.
            let scores = Classifier.scores(text: item.rawText, url: item.sourceURL).values
            return (scores.values.max() ?? 0) < 1.5
        }
    }
}

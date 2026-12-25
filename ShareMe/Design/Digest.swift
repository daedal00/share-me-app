import Foundation
import ShareMeKit

/// Everything a card needs that would otherwise be decoded and worked out again each time it's drawn.
///
/// Each part is worked out when it's first asked for. Home goes through all saves but shows only a few, so what it needs of
/// all of them mustn't take their details.
@MainActor
final class Digest {
    private(set) lazy var details: ItemDetails = {
        LibraryWork.count(\.detailsRead)
        return ItemDetails.decode(data)
    }()
    /// A held save's has no coordinates, so no cover asks Apple Maps about its place until it has been opened.
    private(set) lazy var glance = Glance(isHeld ? unplaced : whole, note: note)
    private(set) lazy var subtitle = whole.subtitle
    /// Nothing says what it is.
    private(set) lazy var isUnnamed = SaveName.isMissing(in: outline)
    /// "Reel by @mina", which nobody could tell from others.
    private(set) lazy var saysOnlyWho = SaveName.saysOnlyWho(outline)
    private(set) lazy var isLinkOnly = Glance.looksLinkOnly(outline) && glance.isLinkOnly
    private lazy var fit = DinnerFit(title: outline.title, ingredientCount: details.recipe?.ingredients.count ?? 0)
    private lazy var fitByTitle = DinnerFit(title: outline.title, ingredientCount: 2)

    /// Without the details. Its text says only whether there is any.
    private let outline: ParsedItem
    private let data: Data?
    private let note: String?
    private let isHeld: Bool
    private var unplaced: ParsedItem {
        var item = whole
        item.details.place?.latitude = nil
        item.details.place?.longitude = nil
        return item
    }
    private var whole: ParsedItem {
        var whole = outline
        whole.details = details
        return whole
    }

    /// Whether it can be cooked from is only a question for people who cook. For others a dessert is still no dinner.
    func dinnerFit(cooks: Bool) -> DinnerFit {
        guard outline.category == .recipe else { return .good }
        return cooks ? fit : fitByTitle
    }

    private struct Key: Equatable {
        let details: Data?
        let title, category, platform: String
        let hasText, isHeld: Bool
        let author, source, note: String?
    }

    private static var known: [UUID: (key: Key, digest: Digest)] = [:]

    static func of(_ item: Item) -> Digest {
        // Whether there's any text matters, not what it says.
        let hasText = item.rawText.contains { !$0.isWhitespace }
        let key = Key(details: item.detailsData, title: item.title, category: item.categoryRaw, platform: item.platformRaw, hasText: hasText, isHeld: item.isHeld,
                      author: item.author, source: item.sourceURLString, note: item.note)
        if let entry = known[item.id], entry.key == key { return entry.digest }
        let digest = Digest(item, hasText: hasText)
        known[item.id] = (key, digest)
        return digest
    }

    private init(_ item: Item, hasText: Bool) {
        outline = ParsedItem(category: item.category, title: item.title, author: item.author, platform: item.platform, sourceURL: item.sourceURL,
                             rawText: hasText ? "text" : "")
        data = item.detailsData
        note = item.note
        isHeld = item.isHeld
    }
}

@MainActor
extension Item {
    var digest: Digest { Digest.of(self) }

    /// Only a link came, and there's nothing else to show yet.
    var isLinkOnly: Bool { status != .pending && digest.isLinkOnly }

    func needsName(_ digest: Digest) -> Bool { status != .pending && !titleIsEdited && (digest.isUnnamed || (importID != nil && digest.saysOnlyWho)) }

    var missingPart: String { category.missingPart }

    /// Why there's less here than there could be, when the link couldn't be read.
    var readProblem: String? {
        guard status == .failed else { return nil }
        let what = platform == .web ? "page" : "post"
        return ReadRetry.hasGivenUp(failures: readFailures) ? "Couldn’t read this \(what). To try once more, choose Read Again."
            : "Couldn’t reach this \(what). \(AppInfo.name) will try again."
    }

    /// Instagram gives us a post's words without its link at times. The person can still get back to it there.
    var lacksLink: Bool { platform == .instagram && sourceURL == nil && status != .pending }
}

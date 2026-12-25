import Foundation
import SwiftData
import ShareMeKit

enum ItemStatus: String, Codable {
    case pending
    case parsed
    /// The link couldn't be read. It's tried again later.
    case failed
}

@Model
final class Item {
    var id: UUID = UUID()
    /// When it was last saved, which is what the library sorts by. Saving a post again moves it to the top.
    var createdAt: Date = Date.now
    /// When it was first saved. Saving it again doesn't change this.
    var firstSavedAt: Date?
    var categoryRaw: String = "idea"
    var platformRaw: String = "web"
    var title: String = ""
    var summary: String?
    /// The address of the post's picture, or `ownPicture`.
    var imageURLString: String?
    var sourceURLString: String?
    /// Instagram's number for a reel that was sent there. It isn't part of the reel's address, so it can't be made into a link.
    var reelID: String?
    var author: String?
    var rawText: String = ""
    var note: String?
    var isFavorite: Bool = false
    /// "Cooked", "Been there", "Bought", "Done" depending on category. Change it with `markDone`.
    var isDone: Bool = false
    var doneAt: Date?
    /// The ids of collections where it was ticked off, or not to be, whatever `isDone` says. Others follow `isDone`.
    var doneIn: [String] = []
    var notDoneIn: [String] = []
    var statusRaw: String = "pending"
    /// When its link was last read. Nil means everything here comes from the shared text.
    var readAt: Date?
    /// Failed reads in a row while online, and the last one. See `ReadRetry`.
    var readFailures: Int = 0
    var readFailedAt: Date?
    var detailsData: Data?
    var checkedIngredients: [Int] = []
    /// How many times the recipe as written: 2 doubles it.
    var servingsScale: Double = 1.0
    var collections: [ItemCollection]? = []
    var lastOpenedAt: Date?
    /// The last time it was opened on an earlier day than `lastOpenedAt`.
    var openedBefore: Date?
    /// When the person means to cook it, go there or buy it.
    var plannedFor: Date?
    /// Set by "Not Now": keeps it from being suggested until then.
    var restingUntil: Date?
    /// The person chose this category, so reading the post again must not change it.
    var categoryIsChosen: Bool = false
    /// The person typed this name or recipe, so reading the post again must not replace it.
    var titleIsEdited: Bool = false
    var recipeIsEdited: Bool = false
    /// Where its words come from. Nil means they may be the person's own, and then others only get them if the person says so.
    var originRaw: String?
    /// What the page alone would call it.
    var pageTitle: String?
    /// The person pasted or pictured words for it. A save can come with words, which says nothing about what they did.
    var wordsAreAdded: Bool = false
    /// Words arrived from a picture and its page hasn't been opened since, so they open no link and go nowhere.
    var isHeld: Bool = false
    /// One of several shared pictures that the sheet never showed.
    var isUnseen: Bool = false
    /// The import from Instagram it came in with. Nil for everything saved here.
    var importID: UUID?
    /// The ids of collections the person put it in, or took it out of. An import's Undo leaves those as they are.
    var handFiled: [String] = []

    init(id: UUID = UUID(), createdAt: Date = .now, category: ItemCategory = .idea, platform: SourcePlatform = .web,
         title: String, sourceURL: URL? = nil, status: ItemStatus = .pending, note: String? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.firstSavedAt = createdAt
        self.categoryRaw = category.rawValue
        self.platformRaw = platform.rawValue
        self.title = title
        self.sourceURLString = sourceURL?.absoluteString
        self.note = note
        self.statusRaw = status.rawValue
    }

    var category: ItemCategory {
        get { ItemCategory(rawValue: categoryRaw) ?? .idea }
        set { categoryRaw = newValue.rawValue }
    }

    var platform: SourcePlatform {
        get { SourcePlatform(rawValue: platformRaw) ?? .web }
        set { platformRaw = newValue.rawValue }
    }

    var status: ItemStatus {
        get { ItemStatus(rawValue: statusRaw) ?? .parsed }
        set { statusRaw = newValue.rawValue }
    }

    var origin: WordsOrigin? {
        get { originRaw.flatMap(WordsOrigin.init(rawValue:)) }
        set { originRaw = newValue?.rawValue }
    }

    /// Says that words from there are part of it now, or details the person gave. Once there are some of their own, that stays so.
    func mix(in new: WordsOrigin?) {
        if origin == .page { origin = new == .page ? .page : nil }
    }

    var details: ItemDetails {
        get { LibraryWork.count(\.detailsRead); return ItemDetails.decode(detailsData) }
        set { detailsData = newValue.encoded() }
    }

    /// Stands where a picture's address would be when the person shared the picture itself. `ImageStore` has the only copy.
    static let ownPicture = "own:picture"
    var hasOwnPicture: Bool { imageURLString == Self.ownPicture }
    /// Not while it waits to be opened, and never when it's a picture with its link read in it: the person sharing
    /// that link makes a save of its own.
    var takesShares: Bool { !isHeld && !(hasOwnPicture && origin == .picture) }

    var imageURL: URL? { imageURLString.flatMap(URL.init(string:)) }
    var sourceURL: URL? { sourceURLString.flatMap(URL.init(string:)) }

    /// Takes in what was read from the post. A category the person chose, and a name or recipe they typed,
    /// always stay, and so do good details when this reading has worse ones. `isFinal` is false when the link
    /// should be tried again.
    func apply(_ read: ParsedItem, keepCategory: Bool = false, reachedLink: Bool = true, isFinal: Bool = true) {
        var parsed = read
        if keepCategory || categoryIsChosen { parsed.category = category }
        if readAt != nil || details.hasContent {
            if !reachedLink { parsed.category = category }
            parsed = self.parsed.updated(with: parsed, reachedLink: reachedLink)
        }
        if !recipeIsEdited { category = parsed.category }
        platform = parsed.platform
        // A page at a link in a picture doesn't rename the picture.
        if !titleIsEdited, !((isUnseen || hasOwnPicture && origin == .picture) && reachedLink && sourceURL != nil) { title = parsed.title }
        summary = parsed.summary
        if !hasOwnPicture { imageURLString = parsed.imageURL?.absoluteString ?? imageURLString }
        sourceURLString = parsed.sourceURL?.absoluteString ?? sourceURLString
        author = parsed.author ?? author
        rawText = parsed.rawText
        (origin, pageTitle) = (parsed.origin, parsed.pageTitle)
        if recipeIsEdited { mix(in: nil) }
        var new = parsed.details
        let old = details.recipe
        // Kept even while it's filed under something else, for when it's moved back.
        if recipeIsEdited { new.recipe = old }
        if new.recipe?.ingredients != old?.ingredients { checkedIngredients = [] }
        details = new
        status = isFinal ? .parsed : .failed
        if isFinal { (readFailures, readFailedAt) = (0, nil) }
        if reachedLink { readAt = .now }
    }

    /// For a tap, so it's on disk at once. `setDone` is for many at a time, and whoever uses it stores them.
    func markDone(_ done: Bool) {
        setDone(done)
        modelContext?.storeNow()
    }

    func setDone(_ done: Bool) {
        isDone = done
        doneAt = done ? .now : nil
    }

    func toggleFavorite() {
        isFavorite.toggle()
        modelContext?.storeNow()
    }

    /// Ticks an ingredient off while cooking, or back on.
    func toggleIngredient(_ index: Int) {
        if let position = checkedIngredients.firstIndex(of: index) {
            checkedIngredients.remove(at: position)
        } else {
            checkedIngredients.append(index)
        }
        modelContext?.storeNow()
    }

    /// Whether it's ticked off in a collection.
    func isDone(in collection: ItemCollection) -> Bool {
        let id = collection.id.uuidString
        return doneIn.contains(id) || (isDone && !notDoneIn.contains(id))
    }

    /// Ticks it off in a collection. Whether that says something about it elsewhere depends on the collection: see `ticksAreItsOwn`.
    func markDone(_ done: Bool, in collection: ItemCollection) {
        setDone(done, in: collection)
        modelContext?.storeNow()
    }

    func setDone(_ done: Bool, in collection: ItemCollection) {
        // Ticked while the collection was shown another way. Taking that back says nothing about the save elsewhere either.
        let hasItsTick = doneIn.contains(collection.id.uuidString)
        forgetTicks(in: collection)
        if !collection.ticksAreItsOwn, done || !hasItsTick {
            setDone(done)
        } else if done {
            doneIn.append(collection.id.uuidString)
        } else if isDone {
            notDoneIn.append(collection.id.uuidString)
        }
    }

    func forgetTicks(in collection: ItemCollection) {
        let id = collection.id.uuidString
        if doneIn.contains(id) { doneIn.removeAll { $0 == id } }
        if notDoneIn.contains(id) { notDoneIn.removeAll { $0 == id } }
    }

    /// Done with, for all Home cares.
    var isDoneAnywhere: Bool { isDone || !doneIn.isEmpty }

    /// Everything that says whether it's done.
    struct Ticks {
        fileprivate let isDone: Bool, doneAt: Date?, doneIn: [String], notDoneIn: [String]
    }

    var ticks: Ticks { Ticks(isDone: isDone, doneAt: doneAt, doneIn: doneIn, notDoneIn: notDoneIn) }

    /// Undoes what one collection did, and leaves what was ticked elsewhere since.
    func takeBack(from after: Ticks, to before: Ticks, in collection: ItemCollection) {
        let id = collection.id.uuidString
        forgetTicks(in: collection)
        if before.doneIn.contains(id) { doneIn.append(id) }
        if before.notDoneIn.contains(id) { notDoneIn.append(id) }
        // Unless it was done again after that, which has a time of its own.
        if after.doneAt != before.doneAt, doneAt == after.doneAt { (isDone, doneAt) = (before.isDone, before.doneAt) }
    }

    func rename(to name: String) {
        // A name goes to others, and an invite can be pasted into any field.
        let name = SharedInvite.withoutSecrets(name)
        guard name != title else { return }
        title = name
        titleIsEdited = true
    }

    /// What to begin with when renaming it. Words that aren't the page's, or are from a page opened with a private
    /// link, may be private, so nobody makes them its name by accident.
    @MainActor func nameToEdit(sharingOn: Bool? = nil) -> String {
        let isSharing = sharingOn ?? Features.isOn(.sharedCollections)
        return !titleIsEdited && (hasOwnPicture || origin == .picture || isSharing && (origin != .page || sourceURL.map(SharedOffer.isOwnLink) == true)) ? "" : title
    }

    /// A picture that came without words, and hasn't been given a name.
    var isUnnamed: Bool { imageURLString != nil && !titleIsEdited && title == InboxEntry.pictureTitle }

    /// Nothing says what it is, and nobody has said so yet.
    @MainActor
    var needsName: Bool { needsName(digest) }

    func noteHandFiled(_ collection: ItemCollection) {
        let id = collection.id.uuidString
        if !handFiled.contains(id) { handFiled.append(id) }
    }

    /// The person put it in a collection, or took it out, with a tap.
    func choose(_ collection: ItemCollection, isIn: Bool) {
        if isIn {
            file(in: collection)
            CollectionUse.used(collection.id)
        } else {
            takeOut(of: collection)
        }
        modelContext?.storeNow()
    }

    /// - Parameter byHand: false for what an import or its Undo does, which says nothing about the person.
    func file(in collection: ItemCollection, byHand: Bool = true) {
        if byHand { noteHandFiled(collection) }
        guard collections?.contains(where: { $0.id == collection.id }) != true else { return }
        collections = (collections ?? []) + [collection]
    }

    func takeOut(of collection: ItemCollection, byHand: Bool = true) {
        if byHand { noteHandFiled(collection) }
        forgetTicks(in: collection)
        collections?.removeAll { $0.id == collection.id }
    }

    /// Where the person says it is.
    func setPlace(_ place: PlaceDetails, named name: String) {
        var details = details
        details.place = place
        self.details = details
        mix(in: nil)
        // A picture is filed as nothing in particular until someone says where it is.
        if category == .idea { category = .place }
        categoryIsChosen = true
        if isUnnamed { rename(to: name) }
    }

    /// Saves a recipe the person wrote. An empty one gives the recipe back to the app to fill in.
    func saveRecipe(_ recipe: RecipeDetails) {
        // Check marks are stored by position.
        if recipe.ingredients != details.recipe?.ingredients { checkedIngredients = [] }
        details.recipe = recipe
        mix(in: nil)
        recipeIsEdited = recipe != RecipeDetails()
        // It may have been re-sorted while they were typing.
        category = .recipe
        categoryIsChosen = true
    }

    var parsed: ParsedItem {
        ParsedItem(category: category, title: title, summary: summary, imageURL: imageURL, author: author,
                   platform: platform, sourceURL: sourceURL, rawText: rawText, details: details,
                   origin: origin, pageTitle: pageTitle)
    }

    /// For the moment before `LibrarySearch` is ready.
    var searchableText: String {
        let parsed = parsed
        return [title, summary ?? "", note ?? "", author ?? "", rawText, parsed.subtitle].joined(separator: " ")
    }
}

extension ParsedItem {
    /// The one-line description under a card's title, e.g. "8 ingredients · 30 min".
    var subtitle: String {
        let d = details
        // "Web" says nothing that helps find it, so a page goes by its site's name.
        let from = platform == .web ? sourceURL?.host?.replacingOccurrences(of: "www.", with: "") ?? "" : platform.displayName
        switch category {
        case .recipe:
            var parts: [String] = []
            if let count = d.recipe?.ingredients.count, count > 0 { parts.append("\(count) ingredients") }
            if let time = d.recipe?.totalTime { parts.append(time) }
            return parts.isEmpty ? from : parts.joined(separator: " · ")
        case .place:
            return [d.place?.kind, d.place?.city].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? from
        case .product:
            return [d.product?.price, d.product?.store].compactMap { $0 }.joined(separator: " · ").nonEmpty ?? from
        case .trip:
            var parts: [String] = []
            if let days = d.trip?.durationDays { parts.append(days == 1 ? "1 day" : "\(days) days") }
            if let stops = d.trip?.stops.count, stops > 0 { parts.append("\(stops) stops") }
            return parts.isEmpty ? from : parts.joined(separator: " · ")
        case .idea:
            return author ?? from
        }
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

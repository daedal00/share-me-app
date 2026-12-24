#if DEBUG
import Foundation
import ShareMeKit

/// Shared collections without a server or anyone else, for picture tests: `-sampleSharing`.
/// `-sharingState ended` shows how one of them looks when something is up.
@MainActor
final class SampleSharing: SharingService {
    let site = URL(string: "https://share.example")
    var linkSites: [URL] { site.map { [$0] } ?? [] }
    var onChange: () -> Void = {}
    var isOnline: Bool { state != "offline" && state != "unsent" }
    /// The one that `-sharingState` is about. `-openShared` starts there.
    var first: UUID? { collections.first?.id }
    private var collections: [SharedDisplay] = []
    private let state = UserDefaults.standard.string(forKey: "sharingState")

    private typealias Person = SharedDisplay.Person
    private typealias Post = SharedDisplay.Post
    private let ben = Person(name: "Ben"), cara = Person(name: "Cara")
    private func me(isOwner: Bool) -> Person { Person(name: AppConfig.sharedName ?? "Ana", isMe: true, isOwner: isOwner) }

    init() {
        guard AppConfig.hasArgument("-sampleSharing") else { return }
        let me = me(isOwner: true)
        func place(_ name: String, _ city: String, _ latitude: Double, _ longitude: Double, _ picture: String?, by people: [Person], doneBy: Person? = nil) -> Post {
            let details = ItemDetails(place: PlaceDetails(name: name, city: city, latitude: latitude, longitude: longitude))
            return post(name, .place, details, picture, by: people, doneBy: doneBy)
        }
        var trip = SharedDisplay(name: "Highway 1 with friends", style: CollectionStyle(.map, .been), people: [me, ben, cara], posts: [
            place("Point Reyes Lighthouse", "Inverness", 37.9956, -123.0231, "lighthouse", by: [me], doneBy: ben),
            place("Santa Cruz Boardwalk", "Santa Cruz", 36.9643, -122.0177, "pier", by: [ben]),
            place("Bixby Bridge", "Big Sur", 36.3715, -121.9017, "coast", by: [me, cara]),
            place("The motel with the neon sign", "Morro Bay", 35.3658, -120.8499, "motel", by: [cara]),
        ], showsPictures: true)
        apply(state, to: &trip)
        let nails = SharedDisplay(name: "Nails for the wedding", style: CollectionStyle(.looks, .tried), people: [self.me(isOwner: false), Person(name: "Cara", isOwner: true)], posts: [
            post("Chrome, long almond", .idea, ItemDetails(facts: ["Shape: almond", "Finish: chrome"]), "nails", by: [cara]),
            post("Lilac glitter", .idea, .empty, "nail-lilac", by: [self.me(isOwner: false)]),
            post("Cherries on nude", .idea, .empty, nil, by: [cara]),
            post("Cracked gold", .idea, .empty, "nail-gold", by: [cara], doneBy: cara),
        ], isMine: false, hidesPictures: true)
        let recipe = RecipeDetails(servings: "2", totalTime: "25 min", ingredients: ["1 cup orzo", "2 cups chicken broth", "1 lemon, zested and juiced", "2 tbsp butter"],
                                   steps: ["Melt the butter and toast the orzo for 2 minutes.", "Add the broth and simmer for 12 minutes.", "Stir in the lemon."])
        let dinners = SharedDisplay(name: "Dinners", style: CollectionStyle(.list, .made), people: [me, ben], posts: [
            post("One-pan lemon orzo", .recipe, ItemDetails(recipe: recipe), "orzo", by: [ben], doneBy: me),
            post("Garlic noodles", .recipe, .empty, nil, by: [me]),
        ], showsPictures: true)
        collections = [trip, nails, dinners]
    }

    private func post(_ title: String, _ category: ItemCategory, _ details: ItemDetails, _ picture: String?, by people: [Person], doneBy: Person? = nil) -> Post {
        let content = SharedContent(ParsedItem(category: category, title: title, author: "someone.example", platform: .instagram,
                                               sourceURL: URL(string: "https://www.instagram.com/p/\(title.filter { $0.isASCII && $0.isLetter })/"), details: details))
        return Post(content: content, addedBy: people, doneBy: doneBy, isDone: doneBy != nil, picture: picture.flatMap { URL(string: "sample:\($0)") })
    }

    private func apply(_ state: String?, to shared: inout SharedDisplay) {
        switch state {
        case "starting": shared.state = .starting
        case "waiting": shared.state = .problem(.waitingForOwner); makeCaraTheOwner(of: &shared)
        case "stranger", "lateStranger":
            (shared.state, shared.strangers) = (.problem(.strangersHoldUpKeys), [SharedID()])
            if state == "lateStranger" { shared.lateStrangers = shared.strangers }
        case "newKeysLate": shared.state = .problem(.newKeysLate)
        case "removed": shared.state = .removed; makeCaraTheOwner(of: &shared)
        case "ended": shared.state = .ended; makeCaraTheOwner(of: &shared)
        case "withoutKeys": (shared.state, shared.isMine, shared.people) = (.withoutKeys, false, [ben, cara])
        case "stopped": shared.state = .problem(.keysRefused)
        case "needsNew": shared.state = .problem(.needsNewCollection)
        case "notFound": shared.state = .problem(.notFound)
        case "tooMany": shared.state = .problem(.tooManyStarted)
        case "needsUpdate": shared.state = .needsUpdate
        case "refused": (shared.refused, shared.posts[2].status) = (1, .refused)
        case "unsent": (shared.unsent, shared.posts[2].status) = (1, .waiting)
        default: break
        }
    }

    private func makeCaraTheOwner(of shared: inout SharedDisplay) {
        shared.isMine = false
        shared.people = [me(isOwner: false), Person(name: "Cara", isOwner: true), ben]
    }

    // MARK: What the screens ask for

    func opened() async {}
    /// Others' pictures are left out until they're asked for, as the real one does.
    func all() async throws -> [SharedDisplay] {
        collections.map { shared in
            guard !shared.showsPictures else { return shared }
            var shared = shared
            for index in shared.posts.indices where !shared.posts[index].addedBy.contains(where: \.isMe) { shared.posts[index].picture = nil }
            return shared
        }
    }

    func sync(_ id: UUID) async {}

    private func change(_ id: UUID, _ work: (inout SharedDisplay) -> Void) throws {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { throw SharedError.notAllowed }
        work(&collections[index])
    }

    func share(_ offer: SharedOffer, withDone: Bool, name: String, style: CollectionStyle, myName: String, from collection: UUID?) async throws -> UUID {
        let new = SharedDisplay(name: name, style: style, people: [Person(name: myName, isMe: true, isOwner: true)], posts: [], showsPictures: true, startedFrom: collection)
        collections.append(new)
        try await add(offer, to: new.id)
        return new.id
    }

    func add(_ offer: SharedOffer, to id: UUID) async throws {
        try change(id) { shared in
            let me = shared.people.filter(\.isMe)
            shared.posts += offer.parts.map { Post(content: $0.content, addedBy: me, source: $0.id) }
        }
    }

    func mark(_ post: SharedDisplay.Post, done: Bool, in id: UUID) async throws {
        try change(id) { shared in
            guard let index = shared.posts.firstIndex(where: { $0.id == post.id }) else { return }
            shared.posts[index].isDone = done
            shared.posts[index].doneBy = done ? shared.people.first(where: \.isMe) : nil
        }
    }

    func remove(_ post: SharedDisplay.Post, from id: UUID) async throws { try change(id) { $0.posts.removeAll { $0.id == post.id } } }

    func tryAgain(_ id: UUID) async throws {
        try change(id) { shared in
            shared.refused = 0
            for index in shared.posts.indices { shared.posts[index].status = .shared }
        }
    }

    func showPictures(_ isOn: Bool, in id: UUID) async throws { try change(id) { ($0.showsPictures, $0.hidesPictures) = (isOn, !isOn) } }
    func rename(_ id: UUID, to name: String) async throws { try change(id) { $0.name = name } }
    func show(_ id: UUID, as style: CollectionStyle) async throws { try change(id) { $0.style = style } }

    func invite(to id: UUID) async throws -> SentInvite {
        try change(id) { $0.hasInvites = true }
        if AppConfig.hasArgument("-tooManyInvites") { throw SharedFailure.tooMany }
        let invite = SharedInvite()
        return SentInvite(link: invite.link(on: site!)!, expires: AppConfig.now.addingTimeInterval(7 * 86_400))
    }

    func cancelInvites(in id: UUID) async throws { try change(id) { $0.hasInvites = false } }

    func look(_ invite: SharedInvite) async throws -> SharedGreeting {
        guard Features.isOn(.sharedCollections) else { throw SharedFailure.off }
        if AppConfig.hasArgument("-usedInvite") { throw SharedFailure.used }
        return SharedGreeting(name: "Lisbon in May", ownerName: "Cara")
    }

    func join(_ invite: SharedInvite, myName: String) async throws -> UUID {
        let cara = Person(name: "Cara", isOwner: true)
        let new = SharedDisplay(name: "Lisbon in May", style: CollectionStyle(.list, .been), people: [Person(name: myName, isMe: true), cara],
                                posts: [post("The café with the blue tiles", .place, .empty, nil, by: [cara])], isMine: false)
        collections.append(new)
        return new.id
    }

    func planRemoval(of person: SharedID, from id: UUID) async throws -> SharedRemovalPlan {
        guard let shared = collections.first(where: { $0.id == id }) else { throw SharedError.notAllowed }
        let isStranger = shared.strangers.contains(person)
        return SharedRemovalPlan(people: [person], stays: Set(shared.people.map(\.id)).subtracting([person]), leaves: isStranger ? [] : [person], strangers: shared.strangers)
    }

    func remove(_ plan: SharedRemovalPlan, from id: UUID) async throws {
        try change(id) { shared in
            shared.people.removeAll { plan.leaves.contains($0.id) }
            shared.strangers.subtract(plan.strangers)
            if shared.strangers.isEmpty { shared.state = .working }
        }
    }

    func leave(_ id: UUID) async throws { try change(id) { $0.state = $0.isMine ? .ended : .left } }
    func forget(_ shared: SharedDisplay) async throws { collections.removeAll { $0.id == shared.id } }
    func startAgain(_ id: UUID, withDone: Bool) async throws -> UUID { try copy(id, withDone, myName: AppConfig.sharedName ?? "Ana") }
    func startOwn(from shared: SharedDisplay, withDone: Bool, myName: String) async throws -> UUID { try copy(shared.id, withDone, myName: myName) }

    private func copy(_ id: UUID, _ withDone: Bool, myName: String) throws -> UUID {
        guard let old = collections.first(where: { $0.id == id }) else { throw SharedError.notAllowed }
        let new = SharedDisplay(name: old.name, style: old.style, people: [Person(name: myName, isMe: true, isOwner: true)], posts: old.posts.map { post in
            var post = post
            if !withDone { (post.isDone, post.doneBy) = (false, nil) }
            return post
        }, showsPictures: true)
        collections.append(new)
        return new.id
    }
}
#endif

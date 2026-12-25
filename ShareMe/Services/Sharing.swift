import Foundation
import Observation
import ShareMeKit
import UIKit

/// What the sharing screens need. `SharedCollections` does it for real, and samples stand in for it in picture tests.
@MainActor
protocol SharingService: AnyObject {
    /// Where new ones are started. Nil when this build has no server.
    var site: URL? { get }
    /// What an invite's link can begin with.
    var linkSites: [URL] { get }
    var isOnline: Bool { get }
    /// Called when the connection comes or goes.
    var onChange: () -> Void { get set }

    /// When the app opens.
    func opened() async
    func all() async throws -> [SharedDisplay]
    func sync(_ id: UUID) async

    func share(_ offer: SharedOffer, withDone: Bool, name: String, style: CollectionStyle, myName: String, from collection: UUID?) async throws -> UUID
    func add(_ offer: SharedOffer, to id: UUID) async throws
    func mark(_ post: SharedDisplay.Post, done: Bool, in id: UUID) async throws
    func remove(_ post: SharedDisplay.Post, from id: UUID) async throws
    func tryAgain(_ id: UUID) async throws
    func showPictures(_ isOn: Bool, in id: UUID) async throws
    func rename(_ id: UUID, to name: String) async throws
    func show(_ id: UUID, as style: CollectionStyle) async throws

    func invite(to id: UUID) async throws -> SentInvite
    func cancelInvites(in id: UUID) async throws
    func look(_ invite: SharedInvite) async throws -> SharedGreeting
    func join(_ invite: SharedInvite, myName: String) async throws -> UUID
    func planRemoval(of person: SharedID, from id: UUID) async throws -> SharedRemovalPlan
    func remove(_ plan: SharedRemovalPlan, from id: UUID) async throws

    func leave(_ id: UUID) async throws
    func forget(_ shared: SharedDisplay) async throws
    func startAgain(_ id: UUID, withDone: Bool) async throws -> UUID
    func startOwn(from shared: SharedDisplay, withDone: Bool, myName: String) async throws -> UUID
}

/// An invite for one person, ready to send.
struct SentInvite: Equatable {
    let link: URL
    let expires: Date
    var opensApp = false

    func message(name: String) -> String { SharedWords.message(name: name, link: link, opensApp: opensApp) }

    /// It's a key. It stays off the person's other devices, and off this one's clipboard after ten minutes.
    @MainActor
    func copy(name: String) {
        UIPasteboard.general.setItems([["public.utf8-plain-text": message(name: name)]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(600)])
    }
}

/// Shared collections for the screens. While the switch is off, those that are here are paused, and there's no way to more.
@MainActor
@Observable
final class Sharing {
    /// The sheet for joining. Without an invite, it asks for one.
    struct Joining: Identifiable {
        let id = UUID()
        var invite: SharedInvite?
    }

    private(set) var collections: [SharedDisplay] = []
    private(set) var isOnline = true
    /// `collections` has been read at least once.
    private(set) var isKnown = false
    /// Reading it has been tried, whether or not that worked.
    private(set) var wasAsked = false
    /// Something is being done that mustn't be done twice.
    private(set) var isWorking = false
    var joining: Joining?
    /// An invite is about to be shown. Home closes whatever is in front, because a sheet can't come on top of another one.
    private(set) var isComing = false
    /// Home goes there and sets it back to nil.
    var toOpen: UUID?

    @ObservationIgnored let service: any SharingService
    /// Made but not sent yet. Only a few can be open at once, so closing the sheet mustn't waste one.
    private var unsentInvites: [UUID: (invite: SentInvite, people: Set<SharedID>)] = [:]

    init(service: any SharingService) {
        self.service = service
        service.onChange = { [weak self] in Task { await self?.refresh() } }
    }

    var isOn: Bool { Features.isOn(.sharedCollections) }
    var canStart: Bool { isOn && service.site != nil }

    subscript(id: UUID) -> SharedDisplay? { collections.first { $0.id == id } }

    /// The shared version of one in the library, for as long as it's shared.
    func shared(from collection: UUID) -> SharedDisplay? { collections.first { $0.startedFrom == collection && $0.isMine && !$0.isOver } }

    func notice(for shared: SharedDisplay) -> SharedNotice? { shared.notice(isOnline: isOnline) }

    // MARK: Keeping up

    /// When the app opens.
    func opened() async {
        await refresh()
        guard isOn else { return }
        await service.opened()
        await refresh()
    }

    func refresh() async {
        defer { wasAsked = true }
        isOnline = service.isOnline
        do {
            var all = try await service.all()
            for index in all.indices { all[index].isPaused = !isOn }
            if all != collections { collections = all }
            isKnown = true
        } catch {} // the phone is locked, so what was here still holds
    }

    /// For as long as it's on screen.
    func watch(_ id: UUID) async {
        while !Task.isCancelled {
            await service.sync(id)
            await refresh()
            try? await Task.sleep(for: .seconds(20))
        }
    }

    // MARK: Changing

    /// Shows a change at once and sends it after that.
    /// - Returns: what went wrong, for the person to read.
    func change(_ id: UUID, _ work: (any SharingService) async throws -> Void) async -> String? {
        do { try await work(service) } catch {
            await refresh()
            return SharedWords.problem(error, while: .changing)
        }
        await refresh()
        Task {
            await service.sync(id)
            await refresh()
        }
        return nil
    }

    /// Nothing if something else is still going on, so tapping twice does it once.
    @discardableResult
    func once<T>(_ work: () async throws -> T) async rethrows -> T? {
        guard !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        let result = try await work()
        await refresh()
        return result
    }

    // MARK: Inviting and joining

    func invite(to id: UUID) async throws -> SentInvite {
        await refresh()
        // Once someone has left, invites from before that no longer work.
        if let unsent = unsentInvites[id], unsent.invite.expires > .now, let shared = self[id], shared.canInvite, unsent.people.isSubset(of: shared.people.map(\.id)) { return unsent.invite }
        let invite = try await service.invite(to: id)
        await refresh()
        unsentInvites[id] = (invite, Set(self[id]?.people.map(\.id) ?? []))
        return invite
    }

    /// The next one has to be another.
    func sent(_ id: UUID) { unsentInvites[id] = nil }

    func cancelInvites(in id: UUID) async -> String? {
        unsentInvites[id] = nil
        return await change(id) { try await $0.cancelInvites(in: id) }
    }

    func findInvite(in text: String) -> SharedInvite? { SharedInvite.find(in: text, on: service.linkSites) }

    /// Home shows it.
    func show(_ id: UUID) { toOpen = id }

    /// Whether it was an invite. Nothing is joined yet, and if sharing is off they're told so.
    @discardableResult
    func open(_ text: String) -> Bool {
        guard let invite = findInvite(in: text) else { return false }
        come(with: invite)
        return true
    }

    /// Someone tapped an invite's link. If sharing is off they're told so, because otherwise the app would open and do nothing.
    func openLink(_ url: URL) {
        if let invite = findInvite(in: url.absoluteString) { come(with: invite) }
    }

    /// From a sheet, which closes first.
    func askForInvite() { come(with: nil) }

    private func come(with invite: SharedInvite?) {
        isComing = true
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            isComing = false
            joining = Joining(invite: invite)
        }
    }

    // MARK: Going on with another one

    /// The one that took this one's place, if it's still there.
    func next(after shared: SharedDisplay) -> UUID? {
        AppConfig.sharedAgain[shared.id.uuidString].flatMap(UUID.init(uuidString:)).flatMap { id in self[id].map(\.id) }
    }

    /// The same saves in a new collection of this person's own. A second time opens the first one.
    func continueInNew(_ shared: SharedDisplay, withDone: Bool, myName: String) async throws -> UUID? {
        if let next = next(after: shared) { return next }
        return try await once {
            let id = shared.canStartAgain ? try await service.startAgain(shared.id, withDone: withDone) : try await service.startOwn(from: shared, withDone: withDone, myName: myName)
            AppConfig.sharedAgain[shared.id.uuidString] = id.uuidString
            return id
        }
    }
}

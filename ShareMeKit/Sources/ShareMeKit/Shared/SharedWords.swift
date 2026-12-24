import Foundation

/// What a screen says about how a shared collection is doing, and what the person can do about it.
public struct SharedNotice: Equatable, Sendable {
    public enum Way: Equatable, Sendable {
        /// Send again what was refused.
        case tryAgain
        /// The owner's way out: the same saves in a new collection.
        case startAgain
        case seePeople
        case saveCopy
    }

    public let title, text: String
    public var way: Way?
}

extension SharedDisplay {
    /// Nil when all is well. The one that matters most, if there's more than one.
    public func notice(isOnline: Bool) -> SharedNotice? {
        let app = AppInfo.name, owner = owner.flatMap { $0.isMe ? nil : $0.name }
        switch state {
        case .left:
            return SharedNotice(title: "You left", text: "You can still read what was here, or save a copy.", way: .saveCopy)
        case .removed:
            return SharedNotice(title: "You’re no longer in this one", text: "\(owner ?? "The owner") took you off. You can still read what was here, or save a copy.", way: .saveCopy)
        case .ended:
            return SharedNotice(title: isMine ? "You stopped sharing" : "\(owner ?? "The owner") stopped sharing", text: "You can still read what was here, or save a copy.", way: .saveCopy)
        case .withoutKeys:
            return SharedNotice(title: "This stayed on your old iPhone", text: "Sharing doesn’t move to another iPhone. Ask for a new invite, or save a copy.", way: .saveCopy)
        case .needsUpdate:
            return SharedNotice(title: "Update \(app) to change this", text: "It was made with a newer version. Until you update, you can only read it.")
        case .starting where isPaused, .working where isPaused, .problem where isPaused:
            return SharedNotice(title: "Sharing is paused", text: "You can read what’s here, but nobody can change it for now." + (unsent > 0 ? " What you changed before is sent when it’s back." : " Nothing is lost."))
        case .problem(let problem): return notice(problem, owner: owner)
        case .starting:
            return isOnline ? SharedNotice(title: "Setting it up", text: "This takes a moment. Then you can invite people.")
                : SharedNotice(title: "Not shared yet", text: "You’re offline. It’s set up when you’re back online, and then you can invite people.")
        case .working: break
        }
        if refused > 0 {
            return SharedNotice(title: refused == 1 ? "1 change wasn’t shared" : "\(refused) changes weren’t shared", text: "Only you can see what’s marked “Not shared”.", way: .tryAgain)
        }
        if !isOnline {
            return SharedNotice(title: "You’re offline", text: unsent > 0 ? "Others see what you changed when you’re back online." : "This may not be the latest. You can still add things and tick them off.")
        }
        return strangers.isEmpty ? nil : newcomers()
    }

    private func notice(_ problem: SharedEntry.Problem, owner: String?) -> SharedNotice {
        let app = AppInfo.name
        switch problem {
        case .notFound:
            return SharedNotice(title: "This can’t be reached right now", text: "You can read what’s here, but not change it. Try again later. If that doesn’t help, save a copy.", way: .saveCopy)
        case .waitingForOwner:
            return SharedNotice(title: "Waiting for \(owner ?? "the owner")", text: "\(owner ?? "The owner") has to open \(app) once. Until then, others don’t see what you change.")
        case .keysRefused where isMine:
            return SharedNotice(title: "Sharing stopped working", text: "Start a new one with the same saves, then invite everyone again.", way: .startAgain)
        case .needsNewCollection where isMine:
            return SharedNotice(title: "Time for a new one", text: "Too many people have come and gone to remove or invite anyone else here. Start a new one with the same saves, then invite everyone again.", way: .startAgain)
        case .keysRefused, .needsNewCollection:
            return SharedNotice(title: "Sharing stopped working here", text: "Ask \(owner ?? "the owner") for a new collection and an invite, or save a copy.", way: .saveCopy)
        case .strangersHoldUpKeys: return newcomers()
        case .newKeysLate:
            return SharedNotice(title: "You can’t invite anyone right now", text: "Someone left, and closing the door behind them is taking longer than usual. \(app) keeps trying. Everything else works.")
        case .tooManyStarted:
            return SharedNotice(title: "Not shared yet", text: "You’ve started as many as you can this month. This one is set up next month, and until then only you see it.")
        }
    }

    /// Nearly always someone who was invited, so it says that first.
    private func newcomers() -> SharedNotice {
        let count = strangers.count, late = lateStrangers.count, app = AppInfo.name
        guard late > 0 else {
            return SharedNotice(title: count == 1 ? "Someone just joined" : "\(count) people just joined",
                                text: "Wait for them to open \(app) on their \(count == 1 ? "iPhone" : "iPhones"). Then you’ll see \(count == 1 ? "their name" : "their names")."
                                    + (isMine ? " If you don’t see \(count == 1 ? "it" : "them") within a day, you can remove them." : "")
                                    + (state == .problem(.strangersHoldUpKeys) ? " You can invite people again after that." : ""))
        }
        return SharedNotice(title: late == 1 ? "Someone hasn’t said who they are" : "\(late) people haven’t said who they are",
                            text: "Ask the people you invited to open \(app). If it’s none of them, you can remove \(late == 1 ? "that person" : "them").", way: .seePeople)
    }
}

// MARK: - People

public enum SharedWords {
    /// "Ana, Ben and Cara".
    public static func list(_ names: [String]) -> String {
        names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// "Added by you and Ben".
    public static func addedBy(_ people: [SharedDisplay.Person]) -> String {
        "Added by " + list(people.filter(\.isMe).map { _ in "you" } + people.filter { !$0.isMe }.map(\.name))
    }

    /// "Been there, Ana".
    public static func done(_ word: DoneWord, by person: SharedDisplay.Person?) -> String {
        guard let person else { return word.label }
        return "\(word.label), \(person.isMe ? "you" : person.name)"
    }

    /// "With Ana and Ben". Nil when there's nobody else.
    public static func with(_ collection: SharedDisplay) -> String? {
        let names = collection.others.map(\.name), strangers = collection.strangers.count
        let all = names + (strangers == 0 ? [] : [strangers == 1 ? "someone new" : "\(strangers) new people"])
        return all.isEmpty ? nil : "With " + list(all)
    }

    static func commas(_ words: [String?]) -> String { words.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }

    // MARK: Before anything is sent

    /// What goes, in short. The person can open each save to see all of it.
    public static func sent(_ offer: SharedOffer) -> [String] {
        func saves(_ count: Int) -> String { count == 1 ? "1 save" : "\(count) saves" }
        let names = offer.onlyNames, links = offer.onlyLinks, doubtful = offer.onlyDoubtfulLinks, agreed = offer.parts.filter { $0.hasMore && $0.isWhole }.count, posts = offer.parts.count - names - links - doubtful - agreed
        var lines: [String] = []
        if posts > 0 { lines.append("The name, link, picture and details of \(saves(posts)), with a short text from the caption.") }
        if links > 0 { lines.append("Only the name, link and picture of \(saves(links)), because the text may be your own.") }
        if doubtful > 0 { lines.append("Only a name and the link of \(saves(doubtful)), because the \(doubtful == 1 ? "page" : "pages") may be only for you.") }
        if names > 0 { lines.append("Only the name of \(saves(names)) from your own pictures or texts.") }
        if agreed > 0 { lines.append("Everything on \(saves(agreed)) with your own words, as you chose.") }
        if !lines.isEmpty { lines.append("And that you added \(offer.parts.count == 1 ? "it" : "them").") }
        return lines
    }

    /// Nil when no link needs a second look.
    public static func doubtfulLinks(_ offer: SharedOffer) -> String? {
        let count = offer.parts.filter(\.hasDoubtfulLink).count
        return count == 0 ? nil : count == 1 ? "One link may be meant only for you. Check it first." : "\(count) links may be meant only for you. Check them first."
    }

    /// What doesn't go, and why.
    public static func notSent(_ offer: SharedOffer) -> [String] {
        var lines: [String] = []
        if offer.onlyPhotos > 0 { lines.append(offer.onlyPhotos == 1 ? "1 photo without a name stays with you." : "\(offer.onlyPhotos) photos without names stay with you.") }
        if offer.leftOut > 0 { lines.append("\(offer.leftOut == 1 ? "1 save doesn’t" : "\(offer.leftOut) saves don’t") fit. A shared collection holds \(SharedOffer.most).") }
        return lines
    }

    /// Whether others could take this name for the person who reads it: "Added by you".
    public static func canBeName(_ name: String) -> Bool { !SharedLimit.meansYou(name) }

    // MARK: Invites

    /// "Friday, January 1".
    public static func day(_ date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return formatter.string(from: date)
    }

    public static func lasts(until date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        "It lets one person in, once, and works until \(day(date, calendar: calendar, locale: locale))."
    }

    /// What's sent to a friend. The link comes last, on a line of its own.
    /// - Parameter opensApp: whether tapping the link is enough.
    public static func message(name: String, link: URL, opensApp: Bool = false) -> String {
        let how = opensApp ? "tap the link. Or copy this message, open the app, and choose Join With an Invite." : "copy this message, open the app, and choose Join With an Invite."
        return "Join “\(name)” in \(AppInfo.name): \(how)\n\(link.absoluteString)"
    }

    // MARK: Sharing

    /// What a save's row says about what goes, before it's opened.
    public static func hint(_ part: SharedOffer.Part, hasOwnPicture: Bool) -> String {
        if part.hasDoubtfulLink { return part.isWhole && part.hasMore ? "With your own words · Check the link" : "Check the link" }
        if part.isWhole { return part.hasMore ? "With your own words" : "See what goes" }
        let what = part.hasLink ? "Without the text" : hasOwnPicture ? "Only the name goes, not the picture" : "Only the name goes"
        return part.hasMore ? what + " · Tap to choose" : what
    }

    // MARK: Leaving

    /// Asked before someone leaves, or stops sharing: what goes from their phone, and what stays with the others.
    public static func leaving(_ shared: SharedDisplay) -> String {
        (shared.isMine ? "It ends for everyone and goes from this iPhone, with what others added. Save a copy to keep it. Others keep what they’ve already seen."
         : "It goes from this iPhone. Save a copy to keep it. What you added stays with the others.") + (shared.isPaused ? " The others hear of it when sharing is back." : "")
    }

    // MARK: Removing

    public struct Removal: Equatable, Sendable {
        public let title, text, button: String
        /// Someone else would go too, who probably only just joined. Waiting is the better answer.
        public let shouldWait: Bool
    }

    /// Says everything that a yes would do.
    public static func removal(_ plan: SharedRemovalPlan, from collection: SharedDisplay) -> Removal {
        let asked = collection.people.filter { plan.people.contains($0.id) }.map(\.name)
        let newcomers = plan.strangers.subtracting(plan.people).count, unnamed = plan.people.count - asked.count
        let gone = collection.people.filter { plan.leaves.contains($0.id) && !plan.people.contains($0.id) }.map(\.name)
        let who = asked.isEmpty ? (unnamed == 1 ? "this person" : "these \(unnamed) people") : list(asked)
        let isOne = plan.people.count == 1
        var text: [String] = []
        if newcomers > 0 {
            text.append(newcomers == 1 ? "Someone just joined and hasn’t said who they are yet. They’d be removed too, so it’s better to wait until you see their name."
                : "\(newcomers) people just joined and haven’t said who they are yet. They’d be removed too, so it’s better to wait until you see their names.")
        }
        text.append("\(isOne ? "They won’t" : "None of them will") see anything new. They keep what they’ve already seen, and what they added stays.")
        if !gone.isEmpty { text.append("\(list(gone)) already left.") }
        if plan.needsNewCollection { text.append("You won’t be able to invite anyone to this collection after that. You can start a new one with the same saves.") }
        return Removal(title: "Remove \(who)?", text: text.joined(separator: " "), button: newcomers > 0 ? "Remove All \(plan.people.count + newcomers)" : "Remove", shouldWait: newcomers > 0)
    }

    // MARK: When something doesn't work

    public enum Task: Sendable {
        case looking, joining, sharing, inviting, removing, changing
    }

    /// Why it didn't work, and what to do.
    public static func problem(_ error: any Error, while task: Task) -> String {
        if let failure = error as? SharedFailure { return problem(failure, task) }
        switch error as? SharedError {
        case .full: return "This collection is full. It holds \(SharedLimit.saves) saves."
        case .tooLarge: return "That’s too long to share."
        case .needsUpdate: return "Update \(AppInfo.name), then try again."
        case .notReady: return "This isn’t ready yet. Try again in a moment."
        default: return task == .looking || task == .joining ? "This invite can’t be read. Ask for a new one." : general
        }
    }

    /// Whether trying the same invite again can't help: used, ended or unreadable.
    public static func isDeadInvite(_ error: any Error) -> Bool {
        if let failure = error as? SharedFailure { return [.used, .taken, .ended, .notFound, .removed, .left].contains(failure) }
        return error as? SharedError == .unreadable
    }

    private static let general = "That didn’t work. Try again in a moment."

    private static func problem(_ failure: SharedFailure, _ task: Task) -> String {
        let isInvite = task == .looking || task == .joining
        switch failure {
        case .off: return "Sharing is off right now. Try again later."
        case .offline: return "You’re offline. Try again when you’re connected."
        case .later, .slowDown: return "That was a lot at once. Wait a minute, then try again."
        case .waiting, .paused: return "Someone is just joining or leaving. Try again in a moment."
        case .used, .taken: return "This invite was already used. Each one lets one person in, so ask for a new one."
        case .full: return isInvite ? "This collection is full. Someone has to leave before you can join." : "This collection is full. Someone has to leave before you can invite anyone else."
        case .ended: return "This collection isn’t shared any more."
        case .notFound, .removed, .left: return isInvite ? "This invite doesn’t work any more. Ask for a new one." : "This can’t be reached right now. Try again later."
        case .alreadyIn: return "You’re already in this collection."
        case .ownInvite: return "This is your own invite. Send it to someone else."
        case .tooMany: return "Too many invites are still open. Cancel them\(task == .inviting ? "" : " under People"), or wait until they run out."
        case .tooManyStarted: return "You’ve started as many as you can this month. Try again next month."
        case .changed: return "Someone joined or left in the meantime. Look at who’s here, then try again."
        case .needsNewCollection: return "Start a new collection to go on sharing."
        case .badRequest, .unauthorized, .notAllowed, .oldKey, .tooBig, .busy, .failed, .unreachable: return general
        }
    }
}

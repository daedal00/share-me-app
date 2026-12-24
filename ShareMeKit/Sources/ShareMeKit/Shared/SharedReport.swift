import Foundation

/// A complaint about someone or something in a shared collection, for the person to send by email. The server can't read what's
/// shared, so nobody can look into it unless they're told what it is.
public struct SharedReport: Identifiable, Equatable, Sendable {
    public enum Subject: Equatable, Sendable {
        case person(SharedDisplay.Person)
        case post(SharedDisplay.Post)
        case collection
    }

    public let id = UUID()
    public let subject: Subject
    private let collection: String, reference: String?

    /// Nil when it's all the person's own.
    public init?(_ subject: Subject, in shared: SharedDisplay) {
        let isOwn = switch subject {
        case .person(let person): person.isMe
        case .post(let post): post.addedBy.allSatisfy(\.isMe)
        case .collection: shared.people.allSatisfy(\.isMe) && shared.strangers.isEmpty
        }
        guard !isOwn else { return nil }
        (self.subject, collection, reference) = (subject, shared.name, shared.reference)
    }

    public static func == (a: Self, b: Self) -> Bool { a.subject == b.subject && a.collection == b.collection && a.reference == b.reference }

    /// What it's about, as it's called on screen.
    public var name: String {
        switch subject {
        case .person(let person): return person.name
        case .post(let post): return post.content.title
        case .collection: return collection
        }
    }

    /// Everything the email says besides what the person writes. The screen shows this too.
    public var details: [String] {
        var about: [String] = []
        switch subject {
        case .person(let person): about = ["Person: \(line(person.name)) (\(person.id.text))"]
        case .post(let post):
            let people = post.addedBy.filter { !$0.isMe }.map { "\(line($0.name)) (\($0.id.text))" }
            about = ["Save: \(line(post.content.title))", post.content.url.map { "Link: \(line($0.absoluteString, 500))" }, "Added by: \(people.joined(separator: ", "))"].compactMap { $0 }
        case .collection: break
        }
        return about + ["Collection: \(line(collection))" + (reference.map { " (\($0))" } ?? "")]
    }

    /// What helps at once, without waiting for an answer to the email.
    public func whatToDoNow(in shared: SharedDisplay) -> String? {
        guard !shared.isOver else { return nil }
        var ways: [String] = []
        if case .post = subject, shared.canChange { ways.append("You can remove this save for everyone.") }
        if !shared.isMine { ways.append("If you leave, you see nothing more from the people here. Leave is under People.") } else if shared.canChange {
            ways.append("You can remove a person under People. They see nothing new, and can’t add anything. They keep what they’ve already seen.")
        }
        return ways.isEmpty ? nil : ways.joined(separator: " ")
    }

    public func mail(to address: String) -> URL? {
        guard !address.isEmpty else { return nil }
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = address
        mail.queryItems = [URLQueryItem(name: "subject", value: "Report from a shared collection in \(AppInfo.name)"),
                           URLQueryItem(name: "body", value: "What’s wrong with it?\n\n\n\n" + details.joined(separator: "\n"))]
        return mail.url
    }

    /// Others wrote these, so they stay on their own line.
    private func line(_ text: String, _ most: Int = 200) -> String {
        String(text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ").prefix(most))
    }
}

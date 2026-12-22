import Foundation

/// Who reads the posts a phone can't: ShareMe's own server, or one the person runs themselves.
public enum AIReader: Equatable, Sendable {
    case shareMe
    case ownServer(URL)

    var id: String {
        switch self {
        case .shareMe: return "shareme"
        case .ownServer(let url): return url.absoluteString.lowercased()
        }
    }
}

/// What someone has said about sending posts to be read by AI. Nothing may be sent without a yes, and a yes
/// is only for the server it was given for: another one means asking again.
public struct AIPermission: Equatable, Sendable {
    /// Stored on the phone as it is here.
    public private(set) var answers: [String: Bool]

    public init(answers: [String: Bool] = [:]) {
        self.answers = answers
    }

    public func isAllowed(_ reader: AIReader) -> Bool { answers[reader.id] == true }
    public func isAnswered(_ reader: AIReader) -> Bool { answers[reader.id] != nil }
    public mutating func answer(_ allowed: Bool, for reader: AIReader) { answers[reader.id] = allowed }
}

/// The question itself, word for word, so it can be checked against what the app really sends.
public struct AIQuestion: Equatable, Sendable {
    public let title: String
    public let what: String
    public let who: String
    public let why: String
    public let when: String

    public init(for reader: AIReader) {
        title = "Use AI to read posts?"
        what = "The post’s link, its category and its text. That includes text you pasted, typed or saved from a screenshot. Pictures, and notes you add to a save, aren’t sent."
        why = "To fill in what your iPhone couldn’t work out, like ingredients, an address or a price."
        switch reader {
        case .shareMe:
            who = "\(AppInfo.name)’s server, which sends it to Claude, an AI made by another company, Anthropic. Proof of your App Store download and subscription goes to our server too, but not to Anthropic."
            when = "Only when you tap Deep Read. With \(AppInfo.name) Pro, automatically when your iPhone can’t read a post."
        case .ownServer(let url):
            who = "Your own server at \(url.host ?? url.absoluteString). \(AppInfo.name)’s server software sends it on to Claude, an AI made by another company, Anthropic, using your account there."
            when = "Automatically, when your iPhone can’t read a post, and when you tap Deep Read."
        }
    }
}

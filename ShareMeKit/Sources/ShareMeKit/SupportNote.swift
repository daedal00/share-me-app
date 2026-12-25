import Foundation

/// An email the person writes to us, filled in only as far as their mail app will show.
public enum MailDraft {
    public static func url(to address: String, subject: String, body: String) -> URL? {
        guard !address.isEmpty else { return nil }
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = address
        mail.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        return mail.url
    }
}

/// What "Tell Us" sends along: which app on which iOS, and how much is in the library. Numbers only,
/// so no title, link or note can be among them.
public struct SupportNote: Equatable, Sendable {
    public let version: String, build: String, system: String
    public let saves: Int, unnamed: Int, collections: Int

    public init(version: String, build: String, system: String, saves: Int, unnamed: Int, collections: Int) {
        (self.version, self.build, self.system) = (version, build, system)
        (self.saves, self.unnamed, self.collections) = (saves, unnamed, collections)
    }

    /// The same lines on the page and in the email.
    public var details: [String] {
        ["App version: \(version)", "Build: \(build)", "iOS: \(system)",
         "Saves: \(saves)", "Saves with no name: \(unnamed)", "Collections: \(collections)"]
    }

    public func mail(to address: String) -> URL? {
        MailDraft.url(to: address, subject: "About \(AppInfo.name)",
                      body: "What would you like to tell us?\n\n\n\n" + details.joined(separator: "\n"))
    }
}

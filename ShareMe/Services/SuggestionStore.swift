import Foundation
import ShareMeKit

/// Holds the list of sponsored suggestions and picks from it on this phone. The list is the same for
/// everyone, and it's requested without saying who is asking.
@MainActor
@Observable
final class SuggestionStore {
    private var list: [Suggestion] = []
    private var hidden: Set<String>
    private let store: ProStore
    private let isSample = AppConfig.hasArgument("-sampleSuggestions")
    private static let maximumBytes = 1_000_000

    init(store: ProStore) {
        self.store = store
        hidden = AppConfig.isUITesting ? [] : Set(AppConfig.sharedDefaults.stringArray(forKey: "hiddenSuggestions") ?? [])
        if isSample {
            list = [Suggestion(id: "sample", category: .recipe, keywords: ["orzo", "parmesan"], title: "Bronze-cut orzo from Puglia",
                               detail: "Slow-dried, so it stays firm in a one-pan dinner.", advertiser: "Example Pasta Co.", url: URL(string: "https://example.com")!)]
        } else if !AppConfig.isUITesting, let data = try? Data(contentsOf: Self.file) {
            list = (try? Suggestion.decodeList(data)) ?? []
        }
    }

    /// Whether there are ads for Pro to remove.
    var hasAny: Bool { Features.isOn(.suggestions) && !list.isEmpty }

    /// Never for Pro, and never for people running their own server.
    private var isOn: Bool { Features.isOn(.suggestions) && !store.isPro && !ServerClient.usesOwnServer }

    func match(for item: Item) -> Suggestion.Match? {
        guard isOn, item.status != .pending else { return nil }
        return Suggestion.best(for: item.document, from: list, hidden: hidden)
    }

    func hide(_ suggestion: Suggestion) {
        hidden.insert(suggestion.id)
        if !AppConfig.isUITesting { AppConfig.sharedDefaults.set(Array(hidden), forKey: "hiddenSuggestions") }
    }

    /// At most once a day.
    func refresh() async {
        guard !isSample, !AppConfig.isUITesting, isOn, let base = AppConfig.hostedURL else { return }
        let last = AppConfig.sharedDefaults.object(forKey: "suggestionsCheckedAt") as? Date ?? .distantPast
        guard Date.now.timeIntervalSince(last) > 86_400 else { return }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: base.appendingPathComponent("v1/suggestions")),
              let status = (response as? HTTPURLResponse)?.statusCode else { return }
        AppConfig.sharedDefaults.set(Date.now, forKey: "suggestionsCheckedAt")
        if status == 404 {
            list = [] // turned off on the server
            try? FileManager.default.removeItem(at: Self.file)
        } else if status == 200, data.count <= Self.maximumBytes, let fresh = try? Suggestion.decodeList(data) {
            list = fresh
            try? data.write(to: Self.file, options: .atomic)
        }
    }

    private static var file: URL { URL.cachesDirectory.appendingPathComponent("suggestions.json") }
}

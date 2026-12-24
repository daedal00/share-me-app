import Foundation
import ShareMeKit

/// Asks a server to read a post the phone couldn't make sense of. The last resort, never the first step:
/// the server itself answers from a cache shared by everyone before it uses AI.
///
/// Every post sent to be read goes through `read`, which refuses until the person has agreed to it.
@MainActor
@Observable
final class DeepReader {
    enum Failure: Error, Equatable {
        case allowanceUsed
        case nothingToRead
        case unavailable
        case notAllowed
    }

    /// Reads left this month on the free plan, once the server has told us.
    private(set) var remaining: Int?
    private var permission: AIPermission
    /// A post would have been read automatically, had there been an answer.
    private var wantsAnswer = false
    private let store: ProStore
    private let isSample = AppConfig.hasArgument("-sampleDeepRead")
    private static let permissionKey = "aiPermission"

    init(store: ProStore) {
        self.store = store
        let saved = AppConfig.isUITesting ? nil : AppConfig.sharedDefaults.dictionary(forKey: Self.permissionKey) as? [String: Bool]
        permission = AIPermission(answers: saved ?? [:])
    }

    /// Whoever would be sent a post right now. Nil without a server.
    var reader: AIReader? {
        if let own = AppConfig.ownServerURL { return .ownServer(own) }
        return isSample || AppConfig.hostedURL != nil ? .shareMe : nil
    }

    var isAvailable: Bool { reader != nil && Features.isOn(.deepRead) }

    /// Free customers choose when to send a post; Pro and people with their own server get it automatically,
    /// once they've allowed it.
    var isAutomatic: Bool { isAvailable && (ServerClient.usesOwnServer || store.isPro) }

    // MARK: Permission

    var isAllowed: Bool { reader.map { permission.isAllowed($0) } ?? false }
    private var isAnswered: Bool { reader.map { permission.isAnswered($0) } ?? false }

    /// Whether to put the question in the library. Never again once it's been answered, either way.
    var isWaitingForAnswer: Bool { wantsAnswer && isAutomatic && !isAnswered }

    func answer(_ allowed: Bool, for reader: AIReader) {
        permission.answer(allowed, for: reader)
        if !AppConfig.isUITesting { AppConfig.sharedDefaults.set(permission.answers, forKey: Self.permissionKey) }
    }

    /// Asked before each automatic read. The first time, it leaves the question for the library to show.
    func mayReadAutomatically() -> Bool {
        guard isAutomatic else { return false }
        if !isAnswered { wantsAnswer = true }
        return isAllowed
    }

    private struct Body: Encodable {
        let url: String?
        let text: String?
        let category: String?
    }

    private struct ErrorBody: Decodable {
        let code: String
    }

    func read(_ input: ShareInput, category: ItemCategory?) async throws -> ParsedItem {
        guard isAvailable else { throw Failure.unavailable }
        guard isAllowed else { throw Failure.notAllowed }
        let input = input.withoutInviteSecret
        if isSample { return Self.sample(for: input) }
        let body = try JSONEncoder().encode(Body(url: input.url?.absoluteString, text: input.text, category: category?.rawValue))
        let data: Data, http: HTTPURLResponse
        do { (data, http) = try await ServerClient(store: store).send("POST", "v1/extract", body: body, timeout: 40) } catch { throw Failure.unavailable }
        if let left = http.value(forHTTPHeaderField: "X-ShareMe-Remaining").flatMap(Int.init), !store.isPro { remaining = left }
        guard http.statusCode == 200 else {
            switch (try? JSONDecoder().decode(ErrorBody.self, from: data))?.code {
            case "allowance_used": throw Failure.allowanceUsed
            case "nothing_to_read", "declined": throw Failure.nothingToRead
            default: throw Failure.unavailable
            }
        }
        guard let item = try? JSONDecoder().decode(ParsedItem.self, from: data) else { throw Failure.unavailable }
        return item
    }

    /// A made-up reading for UI tests, which have no server.
    private static func sample(for input: ShareInput) -> ParsedItem {
        var item = ExtractionPipeline.parse(input: input, metadata: nil, categoryOverride: .recipe)
        item.details.recipe = RecipeDetails(ingredients: ["1 lb rigatoni", "1 cup cream"], steps: ["Simmer everything in one pot."])
        return item
    }
}

import Foundation

/// Parts of the app that can be shown or hidden without an App Store release. Saving, the library and
/// search aren't here: without them there's no app. Hiding something never deletes what people made with it.
public enum Feature: String, CaseIterable, Sendable {
    case picks
    case planning
    case catchUp
    case weeklyReminder
    case playPosts
    case moreLikeThis
    case collections
    case editDetails
    case groceries
    case instagram
    case deepRead
    case pro
    case suggestions

    /// What a fresh install does before it has heard from the server, and what it does if it never does.
    public var isOnByDefault: Bool { self != .suggestions }

    public var title: String {
        switch self {
        case .picks: return "Today’s Picks"
        case .planning: return "Plan It"
        case .catchUp: return "Catch Up"
        case .weeklyReminder: return "Weekly Reminder"
        case .playPosts: return "Play Posts in the App"
        case .moreLikeThis: return "More Like This"
        case .collections: return "Collections"
        case .editDetails: return "Edit Recipes"
        case .groceries: return "Groceries"
        case .instagram: return "Save by Instagram Message"
        case .deepRead: return "Deep Read"
        case .pro: return "ShareMe Pro"
        case .suggestions: return "Sponsored Suggestions"
        }
    }
}

/// Which features are on. A tester's own choice wins, then the server's, then the default.
public struct FeatureSet: Equatable, Sendable {
    /// What the ShareMe service says.
    public var hosted: [Feature: Bool]
    /// What the person's own server says, or nil when they don't use one.
    public var own: [Feature: Bool]?
    public var local: [Feature: Bool]

    public init(hosted: [Feature: Bool] = [:], own: [Feature: Bool]? = nil, local: [Feature: Bool] = [:]) {
        self.hosted = hosted
        self.own = own
        self.local = local
    }

    public func isOn(_ feature: Feature) -> Bool { local[feature] ?? remote(feature) ?? feature.isOnByDefault }

    /// Turning Pro off gives everyone what it sells, so only our own service can. Anyone can run a server that says so.
    private func remote(_ feature: Feature) -> Bool? {
        feature == .pro ? hosted[.pro] : (own ?? hosted)[feature]
    }

    /// Reads `{"features": {"catchUp": false}}`. Names this version doesn't know, and values that aren't
    /// true or false, are skipped. Nil when it isn't a config at all, so a bad reply can't reset anything.
    public static func decodeRemote(_ data: Data) -> [Feature: Bool]? {
        guard let config = try? JSONDecoder().decode(Config.self, from: data) else { return nil }
        return named(config.features.compactMapValues(\.value))
    }

    public static func named(_ values: [String: Bool]) -> [Feature: Bool] {
        Dictionary(uniqueKeysWithValues: values.compactMap { name, on in Feature(rawValue: name).map { ($0, on) } })
    }

    private struct Config: Decodable {
        struct Value: Decodable {
            let value: Bool?
            init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(Bool.self) }
        }
        let features: [String: Value]
    }
}

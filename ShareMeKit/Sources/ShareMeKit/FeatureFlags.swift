import Foundation

/// Parts of the app that can be shown or hidden without an App Store release. Saving, the library and
/// search aren't here: without them there's no app. Hiding something never deletes what people made with it.
public enum Feature: String, CaseIterable, Sendable {
    case picks
    case planning
    case catchUp
    case weeklyReminder
    case dailyPick
    case playPosts
    case moreLikeThis
    case collections
    case editDetails
    case groceries
    case instagram
    case instagramImport
    case deepRead
    case pro
    case welcomeOffer
    case suggestions
    case interests
    case sharedCollections

    /// What a fresh install does before it has heard from the server, and what it does if it never does.
    /// The App Store build sells nothing, shows no ads and takes no Instagram messages until our own service says so.
    public func isOnByDefault(in build: AppBuild) -> Bool {
        switch self {
        case .suggestions, .welcomeOffer, .sharedCollections: return false
        // These four wait for a later version. The first testers begin with finding.
        case .picks, .planning, .catchUp, .groceries: return build == .development
        // The two that send notifications on their own: testers begin without them.
        case .weeklyReminder, .dailyPick, .instagram, .instagramImport, .pro: return build == .development
        default: return true
        }
    }

    /// Only our own service can turn these on. Anyone can run a server that says so.
    var isOursToTurnOn: Bool { isAboutMoney || self == .instagram || self == .sharedCollections }

    /// Turning Pro off gives everyone what it sells, so someone's own server has no say in it either way.
    var isAboutMoney: Bool { self == .pro || self == .welcomeOffer || self == .suggestions }

    public var title: String {
        switch self {
        case .picks: return "Today’s Picks"
        case .planning: return "Plan It"
        case .catchUp: return "Catch Up"
        case .weeklyReminder: return "Weekly Reminder"
        case .dailyPick: return "Daily Pick"
        case .playPosts: return "Play Posts in the App"
        case .moreLikeThis: return "More Like This"
        case .collections: return "Collections"
        case .editDetails: return "Edit Recipes"
        case .groceries: return "Groceries"
        case .instagram: return "Save by Instagram Message"
        case .instagramImport: return "Bring Instagram Saves"
        case .deepRead: return "Deep Read"
        case .pro: return "\(AppInfo.name) Pro"
        case .welcomeOffer: return "Welcome Offer"
        case .suggestions: return "Sponsored Suggestions"
        case .interests: return "Collections for Anything"
        case .sharedCollections: return "Shared Collections"
        }
    }
}

public enum AppBuild: Sendable {
    /// `release` is what people get from the App Store or TestFlight.
    case release, development
}

/// Which features are on. A tester's own choice wins, then the server's, then the default.
public struct FeatureSet: Equatable, Sendable {
    /// What the ShareMe service says.
    public var hosted: [Feature: Bool]
    /// What the person's own server says, or nil when they don't use one.
    public var own: [Feature: Bool]?
    public var local: [Feature: Bool]
    public let build: AppBuild

    public init(build: AppBuild = .release, hosted: [Feature: Bool] = [:], own: [Feature: Bool]? = nil, local: [Feature: Bool] = [:]) {
        self.build = build
        self.hosted = hosted
        self.own = own
        self.local = local
    }

    public func isOn(_ feature: Feature) -> Bool {
        if feature == .sharedCollections, !isOn(.collections) { return false }
        if let choice = local[feature] { return choice }
        let isOnByDefault = feature.isOnByDefault(in: build)
        guard feature.isOursToTurnOn else { return (own ?? hosted)[feature] ?? isOnByDefault }
        let ours = hosted[feature] ?? isOnByDefault
        return ours && (feature.isAboutMoney || own?[feature] != false)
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

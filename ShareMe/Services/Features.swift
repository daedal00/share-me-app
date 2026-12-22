import Foundation
import ShareMeKit

/// The switches for this install. `Features.isOn(.catchUp)` in a view updates it when a switch changes.
@MainActor
@Observable
final class Features {
    static let shared = Features()
    static func isOn(_ feature: Feature) -> Bool { shared.set.isOn(feature) }

    #if DEBUG
    private(set) var set = FeatureSet(build: .development)
    #else
    private(set) var set = FeatureSet(build: .release)
    #endif
    private static let hostedKey = "hostedFeatures", ownKey = "ownFeatures", ownServerKey = "ownFeaturesServer"
    private static let localKey = "localFeatures", checkedKey = "featuresCheckedAt"
    private var defaults: UserDefaults { AppConfig.sharedDefaults }

    private init() {
        // Held what any server said, Pro included.
        defaults.removeObject(forKey: "remoteFeatures")
        if AppConfig.isUITesting {
            // -features catchUp=off,suggestions=on
            for pair in (UserDefaults.standard.string(forKey: "features") ?? "").split(separator: ",") {
                let parts = pair.split(separator: "=").map(String.init)
                if parts.count == 2, let feature = Feature(rawValue: parts[0]) { set.local[feature] = parts[1] == "on" }
            }
            return
        }
        set.hosted = saved(Self.hostedKey)
        if let own = AppConfig.ownServerURL {
            set.own = defaults.string(forKey: Self.ownServerKey) == own.absoluteString ? saved(Self.ownKey) : [:]
        }
        #if DEBUG
        set.local = saved(Self.localKey)
        #endif
    }

    /// Asks at most once an hour, without saying who is asking. If a server can't be reached, nothing changes.
    /// With someone's own server, ours is still asked, because only it can say whether Pro is for sale.
    func refresh() async {
        guard !AppConfig.isUITesting else { return }
        let own = AppConfig.ownServerURL
        if own?.absoluteString != defaults.string(forKey: Self.ownServerKey) {
            // Another server, or none any more: what the last one said no longer counts.
            defaults.set(own?.absoluteString, forKey: Self.ownServerKey)
            defaults.removeObject(forKey: Self.ownKey)
            defaults.removeObject(forKey: Self.checkedKey)
            set.own = own == nil ? nil : [:]
        }
        let last = defaults.object(forKey: Self.checkedKey) as? Date ?? .distantPast
        guard Date.now.timeIntervalSince(last) > 3600 else { return }
        var reached = false
        if let hosted = AppConfig.hostedURL, let answer = await Self.ask(hosted) {
            reached = true
            save(answer, as: Self.hostedKey)
            if set.hosted != answer { set.hosted = answer }
        }
        if let own, let answer = await Self.ask(own), own == AppConfig.ownServerURL {
            reached = true
            save(answer, as: Self.ownKey)
            if set.own != answer { set.own = answer }
        }
        if reached { defaults.set(Date.now, forKey: Self.checkedKey) }
    }

    private static func ask(_ server: URL) async -> [Feature: Bool]? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: server.appendingPathComponent("v1/config")),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 100_000 else { return nil }
        return FeatureSet.decodeRemote(data)
    }

    private func saved(_ key: String) -> [Feature: Bool] {
        FeatureSet.named(defaults.dictionary(forKey: key) as? [String: Bool] ?? [:])
    }

    private func save(_ features: [Feature: Bool], as key: String) {
        defaults.set(Dictionary(uniqueKeysWithValues: features.map { ($0.key.rawValue, $0.value) }), forKey: key)
    }

    #if DEBUG
    /// Nil goes back to following the server.
    func override(_ feature: Feature, _ on: Bool?) {
        set.local[feature] = on
        save(set.local, as: Self.localKey)
    }
    #endif
}

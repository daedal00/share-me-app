import Foundation
import ShareMeKit

/// Settings and build configuration.
enum AppConfig {
    /// Set per build configuration in `Config/Shared.xcconfig` and exposed via Info.plist.
    static var appGroupIdentifier: String? { info("AppGroupIdentifier") }

    static var sharedDefaults: UserDefaults {
        appGroupIdentifier.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    static var inbox: SharedInbox { .forAppGroup(appGroupIdentifier) }

    /// Nothing is kept between launches, and nobody is asked anything.
    static var isUITesting: Bool { hasArgument("-uiTesting") || isHostingUnitTests }

    private static var isHostingUnitTests: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #else
        false
        #endif
    }

    static func hasArgument(_ name: String) -> Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(name)
        #else
        false
        #endif
    }

    /// The time dinners and plans go by. UI tests run at any hour, so they can fix it: `-clock 20:45`.
    static var now: Date { fixedNow ?? .now }

    private static let fixedNow: Date? = {
        guard isUITesting, let parts = UserDefaults.standard.string(forKey: "clock")?.split(separator: ":").compactMap({ Int($0) }),
              parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now)
    }()

    // MARK: Server

    /// The ShareMe service this build ships with. Empty until `SHAREME_API_URL` is set, and Deep Read
    /// (including its line on the paywall) stays hidden until then.
    static var hostedURL: URL? { info("ShareMeAPIURL").flatMap(serverURL) }

    /// Someone's own server (see `/server`), entered in Settings. Takes the place of the hosted one.
    static var ownServerURL: URL? {
        get { sharedDefaults.string(forKey: "backendURL").flatMap(serverURL) }
        set { sharedDefaults.set(newValue?.absoluteString, forKey: "backendURL") }
    }

    static var ownServerToken: String? {
        get { Keychain.string("backendToken") }
        set { Keychain.set(newValue, for: "backendToken") }
    }

    /// HTTPS only: requests carry credentials and what people save. Plain HTTP is allowed to this machine for development.
    static func serverURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = url.host, !host.isEmpty else { return nil }
        if url.scheme == "https" { return url }
        return url.scheme == "http" && (host == "localhost" || host == "127.0.0.1") ? url : nil
    }

    // MARK: Links

    static var termsURL: URL { info("TermsURL").flatMap(URL.init(string:)) ?? URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")! }
    static var privacyURL: URL? { info("PrivacyPolicyURL").flatMap(URL.init(string:)) }

    static var supportEmail: String? { info("SupportEmail") }

    // MARK: Preferences

    static var useAppleIntelligence: Bool {
        get { sharedDefaults.object(forKey: "useAppleIntelligence") as? Bool ?? true }
        set { sharedDefaults.set(newValue, forKey: "useAppleIntelligence") }
    }

    static var onboardingDone: Bool {
        get { sharedDefaults.bool(forKey: "onboardingDone") }
        set { sharedDefaults.set(newValue, forKey: "onboardingDone") }
    }

    static var weeklyReminder: Bool {
        get { !isUITesting && sharedDefaults.bool(forKey: "weeklyReminder") }
        set { sharedDefaults.set(newValue, forKey: "weeklyReminder") }
    }

    /// What people said they save, in the order the library should show it.
    static var interests: [ItemCategory] {
        get { (sharedDefaults.stringArray(forKey: "interests") ?? []).compactMap(ItemCategory.init(rawValue:)) }
        set { sharedDefaults.set(newValue.map(\.rawValue), forKey: "interests") }
    }

    static var categoryOrder: [ItemCategory] {
        let first = interests
        return first + ItemCategory.allCases.filter { !first.contains($0) }
    }

    // MARK: Selling

    /// UI tests start over each time.
    private static let selling: UserDefaults = {
        let name = "selling-in-tests"
        guard isUITesting, let test = UserDefaults(suiteName: name) else { return sharedDefaults }
        test.removePersistentDomain(forName: name)
        return test
    }()

    /// How many posts have been saved on this phone, deleted ones too, but not the sample recipe.
    static var savesMade: Int {
        get { selling.integer(forKey: "savesMade") }
        set { selling.set(newValue, forKey: "savesMade") }
    }

    /// The sales screen came up by itself, which it does once.
    static var salesScreenShown: Bool {
        get { selling.bool(forKey: "salesScreenShown") }
        set { selling.set(newValue, forKey: "salesScreenShown") }
    }

    /// The welcome price is offered once per install, as it says on the screen.
    static var welcomeOfferShown: Bool {
        get { selling.bool(forKey: "welcomeOfferShown") }
        set { selling.set(newValue, forKey: "welcomeOfferShown") }
    }

    private static func info(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.nonEmpty
    }
}

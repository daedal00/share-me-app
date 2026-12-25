import Foundation
import ShareMeKit

/// Settings and build configuration.
enum AppConfig {
    /// Set per build configuration in `Config/Shared.xcconfig` and exposed via Info.plist.
    static var appGroupIdentifier: String? { info("AppGroupIdentifier") }

    static var sharedDefaults: UserDefaults {
        appGroupIdentifier.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    static var inbox: SharedInbox {
        #if DEBUG
        // Tests take in what's in their inbox into a throwaway library, so theirs isn't one a real share can be in.
        // `-noAppGroup` shows what a real build does without one.
        if isUITesting {
            return hasArgument("-noAppGroup") ? .forAppGroup(nil, own: testInbox) : SharedInbox(directory: testInbox)
        }
        #endif
        return .forAppGroup(appGroupIdentifier)
    }

    #if DEBUG
    /// Another for each launch, so what one test shares isn't in the next one's library.
    private static let testInbox = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID().uuidString)", isDirectory: true)
    #endif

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

    /// UI tests can make one up: `-supportEmail help@example.com`.
    static var supportEmail: String? { info("SupportEmail") ?? (isUITesting ? UserDefaults.standard.string(forKey: "supportEmail") : nil) }

    /// Where links to an invite begin when they open the app. Nil until `INVITE_DOMAIN` is set.
    static var inviteSite: URL? { SharedInvite.site(domain: info("InviteDomain")) }

    // MARK: Preferences

    static var useAppleIntelligence: Bool {
        get { sharedDefaults.object(forKey: "useAppleIntelligence") as? Bool ?? true }
        set { sharedDefaults.set(newValue, forKey: "useAppleIntelligence") }
    }

    static var onboardingDone: Bool {
        get { sharedDefaults.bool(forKey: "onboardingDone") }
        set { sharedDefaults.set(newValue, forKey: "onboardingDone") }
    }

    /// Nil if they never saw the welcome that starts it.
    static var introStep: IntroStep? {
        get { perInstall.string(forKey: IntroStep.key).flatMap(IntroStep.init(rawValue:)) }
        set { perInstall.set(newValue?.rawValue, forKey: IntroStep.key) }
    }

    static var weeklyReminder: Bool {
        get { !isUITesting && sharedDefaults.bool(forKey: "weeklyReminder") }
        set { sharedDefaults.set(newValue, forKey: "weeklyReminder") }
    }

    // MARK: Shared collections

    /// What the others in a shared collection call this person. Asked once.
    static var sharedName: String? {
        get { perInstall.string(forKey: "sharedName") }
        set { perInstall.set(newValue, forKey: "sharedName") }
    }

    /// Which collection took the place of one that couldn't go on, so a second tap doesn't make another.
    static var sharedAgain: [String: String] {
        get { perInstall.dictionary(forKey: "sharedAgain") as? [String: String] ?? [:] }
        set { perInstall.set(newValue, forKey: "sharedAgain") }
    }

    /// What the latest shares gave their saves, for when the share sheet adds to one the app already has.
    static var givenByShares: [Given] {
        get { perInstall.data(forKey: "givenByShares").flatMap { try? JSONDecoder().decode([Given].self, from: $0) } ?? [] }
        set { perInstall.set(try? JSONEncoder().encode(newValue), forKey: "givenByShares") }
    }

    // MARK: Daily Pick

    /// UI tests start over each time.
    static let perInstall: UserDefaults = {
        let name = "defaults-in-tests"
        guard isUITesting, let test = UserDefaults(suiteName: name) else { return sharedDefaults }
        test.removePersistentDomain(forName: name)
        return test
    }()

    static var dailyPick: Bool {
        get { perInstall.bool(forKey: "dailyPick") }
        set { perInstall.set(newValue, forKey: "dailyPick") }
    }

    /// Minutes from midnight.
    static var dailyPickTime: Int {
        get { perInstall.object(forKey: "dailyPickTime") as? Int ?? DailyPick.usualTime }
        set { perInstall.set(newValue, forKey: "dailyPickTime") }
    }

    /// It's offered once. UI tests that aren't about it don't want it on top of what they're doing.
    static var dailyPickAsked: Bool {
        get { perInstall.bool(forKey: "dailyPickAsked") || (isUITesting && !hasArgument("-askDailyPick")) }
        set { perInstall.set(newValue, forKey: "dailyPickAsked") }
    }

    /// What came lately and what's scheduled, so nothing comes twice.
    static var dailyOffers: [DailyPick.Offer] {
        get { perInstall.data(forKey: "dailyOffers").flatMap { try? JSONDecoder().decode([DailyPick.Offer].self, from: $0) } ?? [] }
        set { perInstall.set(try? JSONEncoder().encode(newValue), forKey: "dailyOffers") }
    }

    /// When the weekly reminder comes, and came today.
    static var weeklyDue: [Date] {
        get { perInstall.array(forKey: "weeklyDue") as? [Date] ?? [] }
        set { perInstall.set(newValue, forKey: "weeklyDue") }
    }

    /// When collections have a reminder, and had one today. The Daily Pick leaves those days alone.
    static var remindersDue: [Date] {
        get { perInstall.array(forKey: "remindersDue") as? [Date] ?? [] }
        set { perInstall.set(newValue, forKey: "remindersDue") }
    }

    // MARK: Interests

    /// What people said they save, in the order the library should show it.
    static var interests: [ItemCategory] {
        get { (perInstall.stringArray(forKey: "interests") ?? chosenForTest).compactMap(ItemCategory.init(rawValue:)) }
        set { perInstall.set(newValue.map(\.rawValue), forKey: "interests") }
    }

    /// UI tests can skip the welcome steps: `-chose recipe`.
    private static let chosenForTest: [String] = isUITesting ? [UserDefaults.standard.string(forKey: "chose")].compactMap { $0 } : []

    /// They chose Recipes, so Home may ask what's for dinner.
    static var cooks: Bool { interests.contains(.recipe) }

    static var categoryOrder: [ItemCategory] {
        let first = interests
        return first + ItemCategory.allCases.filter { !first.contains($0) }
    }

    // MARK: Selling

    /// The welcome price is offered once per install, as it says on the screen.
    static var welcomeOfferShown: Bool {
        get { perInstall.bool(forKey: "welcomeOfferShown") }
        set { perInstall.set(newValue, forKey: "welcomeOfferShown") }
    }

    private static func info(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?.nonEmpty
    }
}

/// What Home still has to show someone new, after the welcome: find one of their screenshots, then how to share.
enum IntroStep: String {
    case start, find, share, done
    static let key = "introStep"

    enum Moment { case addedScreenshots, searched, closed }

    /// Nil is an install from before this, and stays that way.
    static func after(_ step: IntroStep?, _ moment: Moment) -> IntroStep? {
        switch (step, moment) {
        case (.start, .addedScreenshots): return .find
        case (.find, .searched): return .share
        case (.find, .closed), (.share, .closed): return .done
        default: return step
        }
    }
}

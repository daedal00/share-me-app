import Foundation

/// The one place the app's name comes from. It's set as APP_DISPLAY_NAME in Config/Shared.xcconfig.
public enum AppInfo {
    public static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "ShareMe"
}

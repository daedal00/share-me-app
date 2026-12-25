import Foundation

/// What the lock screen button opens. The scheme is in Info.plist, so any app can send it: it must never do more
/// than open search. Compiled into the app and the widget.
enum SearchLink {
    static let url = URL(string: "shareme-search://open")!
}

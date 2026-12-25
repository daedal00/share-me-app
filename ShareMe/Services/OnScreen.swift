import UIKit

/// What's on screen over the pages: sheets and alerts, whoever put them up. Asked of UIKit, so a new sheet is
/// looked after without being listed anywhere.
@MainActor
enum OnScreen {
    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private static var covering: [UIViewController] {
        Array(sequence(first: window?.rootViewController?.presentedViewController) { $0?.presentedViewController }.prefix { $0 != nil }.compactMap { $0 })
    }

    static var isCovered: Bool { !covering.isEmpty }

    static var holdsSomethingUnsaved: Bool { covering.contains(where: isUnsaved) }

    /// Closing it would lose something: it has words in a field, won't be swiped away, or is a question.
    static func isUnsaved(_ page: UIViewController) -> Bool {
        page is UIAlertController || page.isModalInPresentation || find(in: page.view) { view in
            if let field = view as? UITextField { return field.text?.isEmpty == false }
            if let text = view as? UITextView { return text.isEditable && !text.text.isEmpty }
            return false
        } != nil
    }

    /// The keyboard for the search page that's showing. Waits for the page to arrive.
    static func focusSearch() async {
        for _ in 0..<20 {
            if let window, let field = find(in: window, where: { $0 is UISearchTextField }), field.isFirstResponder || field.becomeFirstResponder() { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func find(in view: UIView, where matches: (UIView) -> Bool) -> UIView? {
        if matches(view) { return view }
        for child in view.subviews { if let found = find(in: child, where: matches) { return found } }
        return nil
    }
}

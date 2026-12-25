import SwiftUI
import WidgetKit

/// A magnifying glass for the lock screen. It shows nothing of the library and reads nothing.
@main
struct SearchWidget: Widget {
    /// The app's name, which the extension has too.
    private let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Olmi"

    var body: some WidgetConfiguration {
        // A plain string: WidgetKit stops the extension at a text with a value filled into it.
        let title = "Search " + name
        return StaticConfiguration(kind: "Search", provider: Provider()) { _ in
            SearchWidgetView(name: name)
        }
        .configurationDisplayName(title)
        .description("Opens search.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct SearchWidgetView: View {
    let name: String

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: "magnifyingglass").font(.title.weight(.semibold))
        }
        .accessibilityElement()
        .accessibilityLabel("Search \(name)")
        .widgetURL(SearchLink.url)
        .containerBackground(.clear, for: .widget)
    }
}

/// One picture, never refreshed.
private struct Provider: TimelineProvider {
    struct Entry: TimelineEntry { let date = Date.now }

    func placeholder(in context: Context) -> Entry { Entry() }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry()], policy: .never))
    }
}

#Preview(as: .accessoryCircular) {
    SearchWidget()
} timeline: {
    Provider.Entry()
}

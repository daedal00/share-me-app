import SwiftUI
import WidgetKit

/// Up to four pictures of the collection the person chose, on the Home Screen. A tap opens it.
struct ChosenCollectionWidget: Widget {
    private let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Olmi"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShelf.kind, provider: ShelfProvider()) { entry in
            CollectionTile(state: entry.state, appName: name)
                .widgetURL(WidgetShelf.url)
                .containerBackground(Color.page, for: .widget)
        }
        .configurationDisplayName("Collection")
        .description("Pictures from a collection you choose.")
        .supportedFamilies([.systemSmall])
    }
}

private struct ShelfProvider: TimelineProvider {
    struct Entry: TimelineEntry {
        let date = Date.now
        let state: WidgetShelf.State
    }

    private var entry: Entry {
        let group = (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String)
            .flatMap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:))
        return Entry(state: WidgetShelf.read(from: group.map(WidgetShelf.folder)))
    }

    func placeholder(in context: Context) -> Entry { Entry(state: .plain) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(entry) }

    /// The app asks for a new one when something changes. What couldn't be read is tried again, as after an unlock.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = entry
        completion(Timeline(entries: [now], policy: now.state == .plain ? .after(now.date.addingTimeInterval(15 * 60)) : .never))
    }
}

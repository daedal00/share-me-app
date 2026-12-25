import Foundation

/// What the Home Screen widget is given: the chosen collection's name and up to four small copies of its pictures,
/// in the App Group. The widget reads this and nothing else. Compiled into the app and the widget.
struct WidgetShelf: Codable, Equatable {
    /// The collection that was chosen.
    let id: UUID
    let name: String
    /// The files beside this one.
    let pictures: [String]

    /// What a tap on the widget opens. It names nothing: the app opens whichever collection is chosen by then.
    static let url = URL(string: "shareme-search://collection")!
    static let kind = "Collection"
    static let fileName = "shelf.json"

    static func folder(in group: URL) -> URL { group.appendingPathComponent("Widget", isDirectory: true) }

    /// What the widget can show.
    enum State: Equatable {
        /// Nothing is chosen.
        case empty
        /// Something is, and it can't be read now, as on a locked phone.
        case plain
        case collection(name: String, pictures: [Data])
    }

    static func read(from folder: URL?) -> State {
        guard let file = folder?.appendingPathComponent(fileName), FileManager.default.fileExists(atPath: file.path) else { return .empty }
        guard let data = try? Data(contentsOf: file), let shelf = try? JSONDecoder().decode(WidgetShelf.self, from: data) else { return .plain }
        let pictures = shelf.pictures.map { try? Data(contentsOf: file.deletingLastPathComponent().appendingPathComponent($0)) }
        // All of them or none: half a tile would look like an error.
        return pictures.contains(nil) ? .plain : .collection(name: shelf.name, pictures: pictures.compactMap { $0 })
    }
}

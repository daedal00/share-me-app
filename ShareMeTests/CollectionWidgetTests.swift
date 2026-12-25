import SwiftData
import SwiftUI
import WidgetKit
import UIKit
import XCTest
import ShareMeKit
@testable import ShareMe

/// What the Home Screen widget is given, and when it's taken away again.
@MainActor
final class CollectionWidgetTests: XCTestCase {
    private var library: TestLibrary!
    private var widget: CollectionWidget!
    private var folder: URL!
    private var defaults: UserDefaults!
    private var words: [UUID: PictureWords] = [:]
    private var pictures: [UUID: Data] = [:]
    private var reloads = 0

    override func setUp() async throws {
        library = try TestLibrary()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defaults = UserDefaults(suiteName: "widget-tests")
        defaults.removePersistentDomain(forName: "widget-tests")
        (words, pictures, reloads) = ([:], [:], 0)
        widget = makeWidget()
    }

    override func tearDown() async throws {
        Features.shared.override(.collections, nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeWidget() -> CollectionWidget {
        CollectionWidget(folder: folder, undoableDelete: library.undoableDelete, defaults: defaults,
                         words: { [unowned self] in words[$0] }, picture: { [unowned self] in pictures[$0] },
                         reload: { [unowned self] in reloads += 1 })
    }

    @discardableResult
    private func save(_ title: String, in collection: ItemCollection, age: Double = 0, text: String? = "") -> Item {
        let item = Item(createdAt: .now.addingTimeInterval(-age), title: title, status: .parsed)
        item.imageURLString = Item.ownPicture
        library.context.insert(item)
        item.file(in: collection)
        pictures[item.id] = Sample.photo(width: 900 + pictures.count, height: 600)
        words[item.id] = text.map { PictureWords(text: $0) }
        return item
    }

    private func collection(_ name: String = "Nails") -> ItemCollection {
        let made = ItemCollection(name: name)
        library.context.insert(made)
        return made
    }

    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
    private var copies: [String] { files.filter { $0.hasSuffix(".jpg") } }

    private func hasCopy(of item: Item) -> Bool { copies.contains { $0.hasPrefix(item.id.uuidString) } }

    private var shown: (name: String, pictures: Int)? {
        guard case .collection(let name, let pictures) = WidgetShelf.read(from: folder) else { return nil }
        return (name, pictures.count)
    }

    func testNothingIsCopiedUntilACollectionIsChosen() {
        save("Red", in: collection())
        widget.update(in: library.context)
        XCTAssertEqual(files, [])
        XCTAssertEqual(WidgetShelf.read(from: folder), .empty)
    }

    func testTheChosenOnesNameAndFourSmallPictures() throws {
        let nails = collection()
        let saves = (0..<6).map { save("Look \($0)", in: nails, age: Double($0)) }
        widget.choose(nails, in: library.context)
        XCTAssertEqual(shown?.name, "Nails")
        XCTAssertEqual(shown?.pictures, 4)
        XCTAssertEqual(copies.count, 4)
        XCTAssertTrue(saves[..<4].allSatisfy(hasCopy), "the newest four")
        for copy in copies {
            let image = try XCTUnwrap(UIImage(contentsOfFile: folder.appendingPathComponent(copy).path))
            XCTAssertEqual(max(image.size.width, image.size.height), 300)
        }
        XCTAssertGreaterThan(reloads, 0)
        // Nothing to say again.
        let before = reloads
        widget.update(in: library.context)
        XCTAssertEqual(reloads, before)
    }

    func testTheChoiceIsKept() {
        let nails = collection()
        widget.choose(nails, in: library.context)
        XCTAssertEqual(makeWidget().chosen, nails.id)
    }

    func testChoosingAnotherReplacesItAndTurningOffTakesAllAway() {
        let nails = collection(), trip = collection("Lisbon")
        let red = save("Red", in: nails), tram = save("Tram", in: trip)
        widget.choose(nails, in: library.context)
        widget.choose(trip, in: library.context)
        XCTAssertEqual(shown?.name, "Lisbon")
        XCTAssertFalse(hasCopy(of: red))
        XCTAssertTrue(hasCopy(of: tram))
        widget.choose(nil, in: library.context)
        XCTAssertNil(widget.chosen)
        XCTAssertEqual(files, [])
        XCTAssertEqual(WidgetShelf.read(from: folder), .empty)
    }

    func testADeletedSavesCopyGoesAtOnceAndComesBackWithUndo() {
        let nails = collection()
        let red = save("Red", in: nails), gold = save("Gold", in: nails, age: 1)
        widget.choose(nails, in: library.context)
        library.undoableDelete.delete(red, in: library.context)
        widget.update(in: library.context)
        XCTAssertFalse(hasCopy(of: red))
        XCTAssertTrue(hasCopy(of: gold))
        library.undoableDelete.undo()
        widget.update(in: library.context)
        XCTAssertTrue(hasCopy(of: red))
    }

    func testADeletedCollectionGoesAtOnceAndComesBackWithUndo() {
        let nails = collection()
        save("Red", in: nails)
        widget.choose(nails, in: library.context)
        library.undoableDelete.delete(nails, in: library.context)
        widget.update(in: library.context)
        XCTAssertEqual(files, [])
        library.undoableDelete.undo()
        widget.update(in: library.context)
        XCTAssertEqual(shown?.name, "Nails")
        XCTAssertEqual(copies.count, 1)

        library.undoableDelete.delete(nails, in: library.context)
        library.undoableDelete.commit(in: library.context)
        widget.update(in: library.context)
        XCTAssertEqual(files, [])
        XCTAssertNil(widget.chosen)
    }

    func testASaveThatLeavesTakesItsCopyAlong() {
        let nails = collection()
        let red = save("Red", in: nails)
        widget.choose(nails, in: library.context)
        red.takeOut(of: nails)
        widget.update(in: library.context)
        XCTAssertEqual(copies, [])
        // Emptied, it's still the one chosen, by name.
        XCTAssertEqual(shown?.name, "Nails")
        XCTAssertEqual(shown?.pictures, 0)
    }

    func testANewNameTakesTheOldOnesPlace() {
        let nails = collection()
        widget.choose(nails, in: library.context)
        nails.rename(to: "Claws")
        widget.update(in: library.context)
        XCTAssertEqual(shown?.name, "Claws")
    }

    func testCollectionsSwitchedOffLeaveNothing() {
        let nails = collection()
        save("Red", in: nails)
        widget.choose(nails, in: library.context)
        Features.shared.override(.collections, false)
        widget.update(in: library.context)
        XCTAssertEqual(files, [])
        Features.shared.override(.collections, nil)
        widget.update(in: library.context)
        XCTAssertEqual(copies.count, 1)
    }

    func testAPictureOfSomethingPrivateIsNeverCopied() {
        let album = collection("Album")
        let byName = save("Pregnancy week 12", in: album)
        let byPicture = save("Screenshot", in: album, text: "Your HIV test result")
        let byNote = save("Card", in: album)
        byNote.note = "before therapy on Monday"
        let unread = save("Not looked at yet", in: album, text: nil)
        let byAuthor = save("Card two", in: album)
        byAuthor.author = "@ivf.diaries"
        let byPlace = save("Card three", in: album)
        byPlace.details = ItemDetails(place: PlaceDetails(name: "Fertility clinic"))
        let byThing = save("Card four", in: album)
        words[byThing.id] = PictureWords(things: ["church"])
        let fine = save("Cherries", in: album)
        widget.choose(album, in: library.context)
        for item in [byName, byPicture, byNote, unread, byAuthor, byPlace, byThing] { XCTAssertFalse(hasCopy(of: item), item.title) }
        XCTAssertTrue(hasCopy(of: fine))
        // Once it's known to be about something private, a copy goes.
        fine.note = "after my diagnosis"
        widget.update(in: library.context)
        XCTAssertEqual(copies, [])
    }

    func testItKeepsUpByItself() async {
        let nails = collection()
        let red = save("Red", in: nails)
        widget.watch(library.context)
        widget.choose(nails, in: library.context)
        XCTAssertTrue(hasCopy(of: red))
        library.undoableDelete.delete(red, in: library.context)
        await until { !self.hasCopy(of: red) }
        library.undoableDelete.undo()
        await until { self.hasCopy(of: red) }
        nails.rename(to: "Claws")
        await until { self.shown?.name == "Claws" }
        red.takeOut(of: nails)
        await until { self.copies.isEmpty }
    }

    private func until(_ done: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), file: file, line: line)
    }

    func testAShelfThatCantBeReadIsAPlainTile() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("locked".utf8).write(to: folder.appendingPathComponent(WidgetShelf.fileName))
        XCTAssertEqual(WidgetShelf.read(from: folder), .plain)
        XCTAssertEqual(WidgetShelf.read(from: nil), .empty)
    }

    /// The widget has the package in it, and with it the file dates the share inbox reads.
    func testTheWidgetsExtensionSaysWhyItReadsFileDates() throws {
        let file = try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent("ShareMeWidgets.appex/PrivacyInfo.xcprivacy")
        let manifest = try XCTUnwrap(NSDictionary(contentsOf: file), "no privacy manifest")
        let apis = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(apis.compactMap { $0["NSPrivacyAccessedAPIType"] as? String }, ["NSPrivacyAccessedAPICategoryFileTimestamp"])
    }

    func testOnlyTheWidgetsOwnLinkAsksForTheCollection() {
        let router = NotificationRouter()
        for other in ["shareme-search://collection/\(UUID())", "shareme-search://collection?id=\(UUID())", "shareme-search://delete"] {
            router.open(URL(string: other)!, duringWelcome: false)
        }
        router.open(WidgetShelf.url, duringWelcome: true)
        XCTAssertFalse(router.collectionAsked)
        router.open(WidgetShelf.url, duringWelcome: false)
        XCTAssertTrue(router.collectionAsked)
        XCTAssertFalse(router.searchAsked)
    }
}

/// The tile as our code draws it, for review. The system's frame, margins and tint aren't in these.
@MainActor
final class CollectionTileDrawings: XCTestCase {
    func testDrawTheTile() throws {
        let pictures = try ["nail-red", "nail-aura", "nail-check", "nail-gold"].map { name in
            try Data(contentsOf: XCTUnwrap(Bundle.main.url(forResource: "Sample-\(name)", withExtension: "jpg")))
        }
        var states: [(String, WidgetShelf.State)] = [("empty", .empty), ("plain", .plain), ("no-pictures", .collection(name: "Lisbon in June", pictures: []))]
        states += (1...4).map { ("pictures-\($0)", .collection(name: "Nails", pictures: Array(pictures.prefix($0)))) }
        for (mode, scheme, size) in [("light", ColorScheme.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
            for (name, state) in states { try draw(state, as: "\(name)-\(mode)", scheme, size) }
        }
        try draw(.collection(name: "Nails", pictures: pictures), as: "hidden-on-a-locked-phone", .light, .large, redaction: .privacy)
        // What's drawn when the Home Screen is tinted. The tint itself is the system's.
        for (name, state) in states { try draw(state, as: "\(name)-tinted", .dark, .large, mode: .accented) }
    }

    /// Nail tips and faces are at the top of a tall picture.
    func testATallPictureShowsItsTop() throws {
        let size = CGSize(width: 300, height: 900), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let tall = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.green.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 120))
        }
        for count in 1...4 {
            let tile = CollectionTile(state: .collection(name: "Nails", pictures: Array(repeating: tall, count: count)), appName: "Olmi")
                .padding(16).frame(width: 158, height: 158)
            let renderer = ImageRenderer(content: tile)
            let image = try XCTUnwrap(renderer.cgImage)
            // Inside the top of the first picture, past its rounded corner.
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(try XCTUnwrap(image.cropping(to: CGRect(x: 40, y: 20, width: 1, height: 1))), in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertGreaterThan(pixel[1], 150, "\(count) pictures")
            XCTAssertLessThan(pixel[2], 100, "\(count) pictures")
        }
    }

    private func draw(_ state: WidgetShelf.State, as name: String, _ scheme: ColorScheme, _ size: DynamicTypeSize, redaction: RedactionReasons = [],
                      mode: WidgetRenderingMode = .fullColor) throws {
        // A small widget on a 6.1 inch iPhone, with its usual margin.
        let tile = CollectionTile(state: state, appName: "Olmi")
            .padding(16)
            .frame(width: 158, height: 158)
            .background(Color.page)
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
            .redacted(reason: redaction)
            .environment(\.widgetRenderingMode, mode)
        let window = UIHostingController(rootView: tile)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let renderer = ImageRenderer(content: tile)
        renderer.scale = 3
        var image: UIImage?
        // Colors that follow light and dark are read from here.
        window.traitCollection.performAsCurrent { image = renderer.uiImage }
        let attachment = XCTAttachment(image: try XCTUnwrap(image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

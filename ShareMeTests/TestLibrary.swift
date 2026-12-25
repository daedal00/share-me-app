import ImageIO
import SwiftData
import UIKit
import XCTest
import ShareMeKit
@testable import ShareMe

/// An empty library and inbox with a pretend web and disk, thrown away after each test.
@MainActor
final class TestLibrary {
    final class Disk { var isFull = false }
    /// What was asked of Apple Maps. It finds nothing.
    final class Maps { var queries: [String] = [] }

    /// Answers with `page`. Without one, it's like a phone with no connection, or a site that says no.
    final class Web: MetadataFetching, @unchecked Sendable {
        private let lock = NSLock()
        private var _page: LinkMetadata?
        private var _refuses = false
        private var _requests = 0
        private var _delay: Duration = .zero
        var page: LinkMetadata? { get { lock.withLock { _page } } set { lock.withLock { _page = newValue } } }
        var refuses: Bool { get { lock.withLock { _refuses } } set { lock.withLock { _refuses = newValue } } }
        var delay: Duration { get { lock.withLock { _delay } } set { lock.withLock { _delay = newValue } } }
        var requests: Int { lock.withLock { _requests } }

        func fetchMetadata(for url: URL) async throws -> LinkMetadata {
            lock.withLock { _requests += 1 }
            try? await Task.sleep(for: delay)
            if refuses { throw LinkRefused() }
            guard let page else { throw URLError(.notConnectedToInternet) }
            return page
        }
    }

    /// Kept until the tests end, as the app keeps its own. A reading may go on after a test, and SwiftData crashes without it.
    private static var opened: [ModelContainer] = []

    let container: ModelContainer
    let inbox = SharedInbox(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let web = Web()
    let disk = Disk()
    let maps = Maps()
    let network = NetworkStatus(isOnline: true)
    let readsFile = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/reads.json")
    let saver: LibrarySaver
    let undoableDelete: UndoableDelete
    let processor: InboxProcessor
    var context: ModelContext { container.mainContext }

    /// `unfinished` are readings that crashed the app at earlier launches.
    init(unfinished: [UUID] = [], pictures: ImageStore = .shared, deepReader: DeepReader? = nil) throws {
        for id in unfinished { ReadAttempts(file: readsFile).began(id) }
        container = try LibraryStore.openInMemory()
        Self.opened.append(container)
        let disk = disk, maps = maps
        saver = LibrarySaver { context in
            if disk.isFull { throw CocoaError(.fileWriteOutOfSpace) }
            try context.save()
        }
        undoableDelete = UndoableDelete(saver: saver)
        processor = InboxProcessor(deepReader: deepReader, saver: saver, undoableDelete: undoableDelete, inbox: inbox, pictures: pictures,
                                   network: network, pipeline: ExtractionPipeline(fetcher: web), attempts: ReadAttempts(file: readsFile),
                                   locate: { place in
                                       maps.queries.append(place.searchQuery ?? "")
                                       return nil
                                   })
        // Otherwise a failed save could be repaired behind the test's back.
        container.mainContext.autosaveEnabled = false
    }

    func items() throws -> [Item] { try context.fetch(FetchDescriptor<Item>()) }

    func onlyItem(file: StaticString = #filePath, line: UInt = #line) throws -> Item {
        let found = try items()
        XCTAssertEqual(found.count, 1, file: file, line: line)
        return try XCTUnwrap(found.first, file: file, line: line)
    }

    /// Waits until everything has been read.
    func settle(seconds: Int = 10, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<(seconds * 100) where processor.isProcessing { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(processor.isProcessing, "still reading", file: file, line: line)
    }
}

enum Sample {
    /// A photo with a place and a camera in it, as a phone takes them: stored on its side, and marked so.
    static func photo(width: Int = 3000, height: Int = 2000) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let result = NSMutableData()
        let destination = CGImageDestinationCreateWithData(result as CFMutableData, "public.jpeg" as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 73.9, kCGImagePropertyGPSLongitudeRef: "W"] as [CFString: Any],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Phone"] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, image.cgImage!, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return result as Data
    }

    static func properties(_ picture: Data) -> [CFString: Any] {
        CGImageSourceCreateWithData(picture as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] } ?? [:]
    }

    static let link = URL(string: "https://example.com/lemon-bars")!
    static let recipePage = LinkMetadata(
        url: link, title: "Lemon Bars", description: "Our best lemon bars.",
        structured: StructuredData(recipe: RecipeDetails(ingredients: ["1 cup flour", "2 lemons"], steps: ["Bake."]), recipeName: "Lemon Bars"))
}

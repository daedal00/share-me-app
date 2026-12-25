import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import UIKit
import Vision
import ShareMeKit

/// Keeps what search knows about the library ready, so results come while someone types.
@MainActor
@Observable
final class LibrarySearch {
    static let shared = LibrarySearch()

    /// Nil until the library has been read once.
    private var index: SearchIndex?
    /// Whether no picture in the library is still to be read, as of the last look at it.
    private(set) var isAllRead = false
    @ObservationIgnored private let pictures: ImageStore
    /// The saves without a name, so they aren't looked for again at each letter typed.
    private let nameless = Kept<[ObjectIdentifier], [Item]>()
    init(pictures: ImageStore = .shared) { self.pictures = pictures }

    /// The items that fit, best first, compared only with each other. All of them for nothing.
    func results(for query: String, in items: [Item]) -> [Item] {
        find(query, in: items).items
    }

    /// The same, and whether it may have missed. Not known until the library has been read.
    func find(_ query: String, in items: [Item]) -> (items: [Item], isWeak: Bool) {
        guard !query.isEmpty else { return (items, false) }
        guard let index else { return (items.filter { $0.searchableText.localizedCaseInsensitiveContains(query) }, false) }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let found = index.find(query, among: Set(byID.keys))
        return (found.ids.compactMap { byID[$0] }, found.isWeak)
    }

    /// "over $100", when that was asked for and none of these costs that.
    func priceNothingFits(_ query: String, in items: [Item]) -> String? { index?.priceNothingFits(query, among: items.map(\.id)) }

    /// What fits a collection with this name, best first. None until the library has been read. It goes over the whole
    /// library, so it's done away from the main thread, and whoever asks keeps the answer.
    func belonging(to name: String, in items: [Item]) async -> [Item] {
        guard let index else { return [] }
        LibraryWork.count(\.fitsWorkedOut)
        let among = Set(items.map(\.id))
        let found = await Task.detached(priority: .userInitiated) { index.belonging(to: name, among: among) }.value
        // Some may have gone in the meantime.
        let byID = Dictionary(items.filter { !$0.isDeleted && $0.modelContext != nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return found.compactMap { byID[$0] }
    }

    /// Saves a search can't know, because they have no name. With a date in the search, those from around then.
    func unnamed(in items: [Item], around query: String) -> [Item] {
        let all = nameless.value(for: items.map { ObjectIdentifier($0) }) { items.filter(\.needsName) }
        guard let isAround = SearchIndex.savedAround(query) else { return all }
        return all.filter { isAround([$0.createdAt, $0.firstSavedAt].compactMap { $0 }) }
    }

    /// Changes when what’s listed does, or a name someone gave, or more pictures have been read.
    static func changes(in items: [Item], unread: Int = 0) -> [AnyHashable] {
        // Every fifth, and the last: each refresh cancels the one before.
        items.map(\.id) + items.filter(\.titleIsEdited).map(\.title) + [(unread + 4) / 5]
    }

    /// Takes in what changed. Called whenever the search page appears, and when what it lists changes.
    ///
    /// Everything slow is done with copies, away from the main thread.
    func refresh(_ items: [Item]) async {
        guard let copies = await items.copied({ SearchableItem($0) }) else { return }
        let old = index, pictures = pictures
        let (ready, allRead) = await Task.detached(priority: .userInitiated) { [copies] in
            let words = pictures.words(for: copies.map(\.id))
            var index = old ?? SearchIndex()
            index.update(copies.map { $0.document(picture: words[$0.id] ?? PictureWords()) })
            return (index, Set(pictures.unread()).isDisjoint(with: copies.map(\.id)))
        }.value
        guard !Task.isCancelled else { return }
        (index, isAllRead) = (ready, allRead)
    }

    /// Reads pictures saved before search could look into them, one after the other, until all are done or this is
    /// cancelled or the phone is locked. What's found is used the next time the search page appears, so results don't move under a finger.
    /// - Parameter onRead: told what was in each one.
    func readOldPictures(onRead: (UUID, PictureWords) -> Void) async {
        // Launching comes first.
        try? await Task.sleep(for: .seconds(5))
        guard !Task.isCancelled else { return }
        let pictures = pictures
        let ids = await Task.detached(priority: .utility) { pictures.unread() }.value
        guard !ids.isEmpty else { return }
        UIDevice.current.isBatteryMonitoringEnabled = true
        defer { UIDevice.current.isBatteryMonitoringEnabled = false }
        for id in ids {
            var rest = Self.rest
            while rest == nil, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                rest = Self.rest
            }
            guard !Task.isCancelled, !PhoneLock().isLocked() else { return }
            if let words = await pictures.readWords(of: id) {
                onRead(id, words)
                try? await Task.sleep(for: .seconds(rest ?? 1))
            }
        }
    }

    private static var rest: Double? {
        let device = UIDevice.current, process = ProcessInfo.processInfo
        return PictureReadingPace.rest(isCharging: device.batteryState == .charging || device.batteryState == .full, battery: Double(device.batteryLevel),
                                       isSavingPower: process.isLowPowerModeEnabled, isHot: [.serious, .critical].contains(process.thermalState))
    }
}

extension [Item] {
    /// Copies what's needed of each item on the main thread, a few milliseconds at a time: one that's deleted while another
    /// thread reads it would crash the app. Nil if cancelled.
    @MainActor
    func copied<Copy>(_ copy: @MainActor (Item) -> Copy) async -> [Copy]? {
        let clock = ContinuousClock()
        var copies: [Copy] = [], start = clock.now
        copies.reserveCapacity(count)
        for item in self {
            if clock.now - start > .milliseconds(4) {
                // Lets the keyboard come up and the list scroll.
                try? await Task.sleep(for: .milliseconds(2))
                guard !Task.isCancelled else { return nil }
                start = clock.now
            }
            guard !item.isDeleted, item.modelContext != nil else { continue }
            copies.append(copy(item))
        }
        return copies
    }
}

/// What search needs of an item, free of the library, so it can be worked on away from the main thread.
struct SearchableItem: Hashable, Sendable {
    let id: UUID
    private let category: ItemCategory
    private let platform: SourcePlatform
    private let title, rawText: String
    private let summary, note, author, source: String?
    private let details: Data?
    private let collections: [String]
    private let dates: [Date]
    /// As Home counts them: an imported "Reel by @mina" has no name either.
    private let needsName: Bool

    @MainActor
    init(_ item: Item) {
        id = item.id
        category = item.category
        platform = item.platform
        title = item.title
        rawText = item.rawText
        summary = item.summary
        note = item.note
        author = item.author
        source = item.sourceURLString
        details = item.detailsData
        collections = (item.collections ?? []).map(\.name)
        dates = [item.createdAt, item.firstSavedAt].compactMap { $0 }
        needsName = item.needsName
    }

    func document(picture: PictureWords) -> SearchDocument {
        let parsed = ParsedItem(category: category, title: title, summary: summary, author: author, platform: platform, sourceURL: source.flatMap(URL.init(string:)),
                                rawText: rawText, details: ItemDetails.decode(details))
        var document = SearchDocument(id: id, item: parsed, note: note, collections: collections, picture: picture, dates: dates)
        // One still being read isn't asked about yet, and keeps what its title says.
        if needsName { document.isUnnamed = true }
        return document
    }
}

/// Finds out what's in a picture: things, colors and text. All of it on the phone, with what iOS comes with.
enum PictureReader {
    private static let mostThings = 15

    private typealias Reading = (words: PictureWords, isComplete: Bool)
    static let stalls = Stalls()

    /// `isComplete` is false if Vision couldn't run, which happens in the simulator, or didn't answer within `limit` seconds,
    /// which can happen the first time the system loads it. Then it's worth another try later.
    static func read(_ image: CGImage, limit: TimeInterval = 30) async -> (words: PictureWords, isComplete: Bool) {
        guard stalls.mayTry else { return (PictureWords(), false) }
        LibraryWork.count(\.picturesLookedAt)
        let things = VNClassifyImageRequest(), text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.automaticallyDetectsLanguage = true
        let reading = await FirstAnswer<Reading>.within(limit, qos: .utility, orElse: {
            stalls.stalled()
            things.cancel()
            text.cancel()
        }) {
            let handler = VNImageRequestHandler(cgImage: image)
            // One at a time, so one that fails doesn't take the other with it.
            let sawThings = (try? handler.perform([things])) != nil
            let sawText = (try? handler.perform([text])) != nil
            let labels = (things.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.7) }
                .sorted { $0.confidence > $1.confidence }.prefix(mostThings).map(\.identifier)
            let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.4 }.map(\.string)
            return (PictureWords(things: labels, colors: colors(of: image), text: lines.joined(separator: "\n")), sawThings && sawText)
        }
        if reading?.isComplete == true { stalls.startOver() }
        return reading ?? (PictureWords(), false)
    }

    private static func colors(of image: CGImage) -> [String] {
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return isDrawn ? PictureWords.colors(of: pixels, width: side, height: side) : []
    }
}

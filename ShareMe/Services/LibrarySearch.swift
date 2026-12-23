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
    @ObservationIgnored private let pictures: ImageStore
    @ObservationIgnored private var isReadingPictures = false
    /// Pictures saved before search could look into them are read a few at a time, to go easy on the battery.
    private static let picturesAtOnce = 60

    init(pictures: ImageStore = .shared) { self.pictures = pictures }

    /// The items that fit, best first. All of them for nothing.
    func results(for query: String, in items: [Item]) -> [Item] {
        guard !query.isEmpty else { return items }
        guard let index else { return items.filter { $0.searchableText.localizedCaseInsensitiveContains(query) } }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return index.search(query).compactMap { byID[$0] }
    }

    /// Takes in what changed. Called whenever the search page appears, and when what it lists changes.
    func refresh(_ items: [Item]) async {
        let words = await pictures.words(for: items.map(\.id))
        var documents: [SearchDocument] = []
        documents.reserveCapacity(items.count)
        for (number, item) in items.enumerated() {
            // Lets the keyboard come up in the meantime.
            if number % 100 == 99 { await Task.yield() }
            guard !Task.isCancelled else { return }
            guard !item.isDeleted, item.modelContext != nil else { continue }
            documents.append(item.searchDocument(picture: words[item.id] ?? PictureWords()))
        }
        let old = index
        let ready = await Task.detached(priority: .userInitiated) { [documents] in
            var index = old ?? SearchIndex()
            index.update(documents)
            return index
        }.value
        guard !Task.isCancelled else { return }
        index = ready
        readPictures(of: items.map(\.id).filter { words[$0] == nil })
    }

    /// What's found is used the next time the page appears, so results don't move under a finger.
    private func readPictures(of ids: [UUID]) {
        guard !isReadingPictures, !ids.isEmpty else { return }
        isReadingPictures = true
        Task {
            var read = 0
            for id in ids where read < Self.picturesAtOnce {
                if await pictures.readWords(of: id) != nil { read += 1 }
            }
            isReadingPictures = false
        }
    }
}

extension Item {
    @MainActor
    func searchDocument(picture: PictureWords) -> SearchDocument {
        SearchDocument(id: id, item: parsed, note: note, collections: (collections ?? []).map(\.name), picture: picture, dates: [createdAt, firstSavedAt].compactMap { $0 })
    }
}

/// Finds out what's in a picture: things, colors and text. All of it on the phone, with what iOS comes with.
enum PictureReader {
    private static let mostThings = 15

    /// `isComplete` is false if Vision couldn't run, which happens in the simulator. Then it's worth another try later.
    static func read(_ image: CGImage) async -> (words: PictureWords, isComplete: Bool) {
        await Task.detached(priority: .utility) {
            let things = VNClassifyImageRequest(), text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(cgImage: image)
            // One at a time, so one that fails doesn't take the other with it.
            let sawThings = (try? handler.perform([things])) != nil
            let sawText = (try? handler.perform([text])) != nil
            let labels = (things.results ?? []).filter { $0.hasMinimumRecall(0.01, forPrecision: 0.7) }
                .sorted { $0.confidence > $1.confidence }.prefix(mostThings).map(\.identifier)
            let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.4 }.map(\.string)
            return (PictureWords(things: labels, colors: colors(of: image), text: lines.joined(separator: "\n")), sawThings && sawText)
        }.value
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

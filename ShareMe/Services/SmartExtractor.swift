import Foundation
import ShareMeKit

/// Understands a share as cheaply as possible, stopping as soon as the result is good enough:
/// 1. rules on the phone (free, instant, offline);
/// 2. Apple Intelligence on the phone, where available (free, private);
/// 3. a server (see `DeepReader`), only for what's left, and only with permission.
struct SmartExtractor {
    var pipeline = ExtractionPipeline()
    var useAppleIntelligence: Bool = AppConfig.useAppleIntelligence

    func extract(_ input: ShareInput, categoryOverride: ItemCategory?, deepReader: DeepReader?) async -> Reading {
        var reading = await pipeline.read(input, categoryOverride: categoryOverride)
        reading.item = await refineOnPhone(reading.item, categoryOverride: categoryOverride)
        if let better = await readOnServer(reading.item, categoryOverride: categoryOverride, deepReader: deepReader) {
            // The server can sometimes reach what the phone couldn't.
            (reading.item, reading.reachedLink) = (better, true)
        }
        return reading
    }

    func refine(_ item: ParsedItem, categoryOverride: ItemCategory?, deepReader: DeepReader?) async -> ParsedItem {
        let item = await refineOnPhone(item, categoryOverride: categoryOverride)
        return await readOnServer(item, categoryOverride: categoryOverride, deepReader: deepReader) ?? item
    }

    private func refineOnPhone(_ item: ParsedItem, categoryOverride: ItemCategory?) async -> ParsedItem {
        var item = item
        if ReadQuality.assess(item) == .thin, useAppleIntelligence {
            #if canImport(FoundationModels)
            if #available(iOS 26.0, *) { item = await AIRefiner.refine(item, lockedCategory: categoryOverride) }
            #endif
        }
        return item
    }

    private func readOnServer(_ item: ParsedItem, categoryOverride: ItemCategory?, deepReader: DeepReader?) async -> ParsedItem? {
        guard let deepReader, ReadQuality.assess(item) != .complete,
              item.sourceURL != nil || item.rawText.count >= 40,
              await deepReader.mayReadAutomatically(),
              let better = try? await deepReader.read(Self.input(for: item), category: categoryOverride) else { return nil }
        return Self.combine(better, over: item)
    }

    static func input(for item: ParsedItem) -> ShareInput {
        ShareInput(url: item.sourceURL, text: item.rawText.isEmpty ? nil : item.rawText, origin: item.origin)
    }

    /// The server's reading, keeping anything the phone already had that it lacks.
    static func combine(_ better: ParsedItem, over item: ParsedItem) -> ParsedItem {
        var result = better
        result.imageURL = better.imageURL ?? item.imageURL
        result.author = better.author ?? item.author
        result.platform = item.platform
        result.sourceURL = item.sourceURL ?? better.sourceURL
        // The server read the same words, and doesn’t know whose they are.
        (result.origin, result.pageTitle) = (item.origin, item.pageTitle)
        if item.rawText.count > better.rawText.count { result.rawText = item.rawText }
        return result
    }
}

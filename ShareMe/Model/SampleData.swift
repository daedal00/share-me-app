import Foundation
import SwiftData
import UIKit
import ShareMeKit

/// Realistic library content for SwiftUI previews, screenshots and UI tests (`-seedSampleData`).
enum SampleData {
    @MainActor
    static func insert(into context: ModelContext) {
        for (offset, parsed) in items.enumerated() {
            let item = Item(createdAt: AppConfig.now.addingTimeInterval(Double(-offset * offset) * 3600 * 20), title: parsed.title)
            item.apply(parsed)
            if offset == 0 { item.isFavorite = true }
            if offset == 2 { item.markDone(true) }
            context.insert(item)
        }
        try? context.save()
    }

    #if DEBUG
    /// The same library with drawn pictures and a few more kinds of save, to show the design (`-showcase`).
    @MainActor
    static func insertShowcase(into context: ModelContext) {
        let day: Double = 86_400
        insert(into: context)
        for item in (try? context.fetch(FetchDescriptor<Item>())) ?? [] {
            for (word, picture) in [("orzo", "orzo"), ("Café Quill", "cafe"), ("nails", "nails"), ("kitchen", "home"), ("cookies", "cookies")] where item.title.contains(word) {
                item.imageURLString = "sample:\(picture)"
            }
            // Old enough to come before the newer dinners.
            if item.title.contains("orzo") { item.createdAt = AppConfig.now.addingTimeInterval(-3 * day) }
            if item.title.contains("cookies") { item.markDone(true) }
        }
        func reel(_ id: String) -> URL? { URL(string: "https://www.instagram.com/reel/\(id)/") }
        let noodles = RecipeDetails(servings: "2 servings", totalTime: "15 min",
                                    ingredients: ["8 oz spaghetti", "2 tbsp white miso", "3 tbsp butter", "1 tsp black pepper", "2 scallions"],
                                    steps: ["Boil the spaghetti until tender.", "Whisk the miso and butter with a splash of the water.", "Toss, and top with scallions."])
        let extras: [(age: Double, note: String?, parsed: ParsedItem)] = [
            (0.1, nil, ExtractionPipeline.parse(input: ShareInput(url: reel("C5one")), metadata: nil, categoryOverride: .recipe)),
            (0.2, "The red ones for the wedding", ExtractionPipeline.parse(input: ShareInput(url: reel("C5two")), metadata: nil)),
            (1, nil, ParsedItem(category: .recipe, title: "Miso butter noodles", platform: .text, details: ItemDetails(recipe: noodles))),
            (1.2, nil, ParsedItem(category: .place, title: "Studio Petal", platform: .instagram, sourceURL: reel("C5three"), rawText: "Studio Petal",
                                  details: ItemDetails(place: PlaceDetails(name: "Studio Petal", address: "12 Alder St, Brooklyn", city: "Brooklyn", kind: "Nail Salon",
                                                                           latitude: 40.6818, longitude: -74.0003)))),
            (1.4, nil, ParsedItem(category: .idea, title: "Cherry nails for spring", imageURL: URL(string: "sample:cherries"), platform: .instagram,
                                    sourceURL: reel("C5four"), rawText: "Cherry nails for spring")),
        ]
        for extra in extras {
            let item = Item(createdAt: AppConfig.now.addingTimeInterval(-extra.age * day), title: extra.parsed.title, note: extra.note)
            item.apply(extra.parsed)
            context.insert(item)
        }
        try? context.save()
    }
    #endif

    /// Draws a phone-like screenshot of a recipe post and runs it through the real text recognition.
    @MainActor
    static func importScreenshot(with processor: InboxProcessor, into context: ModelContext) async {
        let size = CGSize(width: 1179, height: 1400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { renderer in
            UIColor.white.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            let lines = ["9:41", "Miso butter noodles", "Ingredients", "8 oz spaghetti", "2 tbsp white miso", "3 tbsp butter",
                         "Method", "1. Boil the spaghetti until tender.", "2. Whisk the miso and butter together.", "4,210 likes"]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 60, y: 60 + index * 120),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 52), .foregroundColor: UIColor.black])
            }
        }
        if let text = await ScreenshotReader.text(in: data) { processor.add(ShareInput(text: text), into: context) }
    }

    static let items: [ParsedItem] = [
        ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C4orzo/")), metadata: LinkMetadata(
            description: """
            8,102 likes, 95 comments - anna.example on May 2, 2024: "One-pan lemon orzo dinner in 25 minutes!

            Ingredients
            1 cup orzo
            2 cups chicken broth
            1 lemon, zested and juiced
            2 tbsp butter
            1/2 cup parmesan
            a handful of basil

            Method
            1. Melt the butter and toast the orzo for 2 minutes.
            2. Add broth and simmer until absorbed, about 12 minutes.
            3. Stir in lemon zest, juice and parmesan.
            4. Top with basil and serve.
            Serves 2 #recipe #orzo"
            """)),
        ExtractionPipeline.parse(input: ShareInput(text: "the coziest cafe in the city ☕️ get the cardamom bun 📍 Café Quill, 48 Alder St, Brooklyn https://www.tiktok.com/@example/video/1"), metadata: nil),
        ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.fern.example/linen-jacket")), metadata: LinkMetadata(
            title: "Cropped Linen Jacket | Fern", siteName: "Fern", priceAmount: "64.00", priceCurrency: "USD",
            structured: StructuredData(productName: "Cropped Linen Jacket", productPrice: "$64"))),
        ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C4pch/")), metadata: LinkMetadata(
            description: #"2,301 likes, 40 comments - jo.example on June 9, 2024: "Pacific Coast Highway road trip 🚗 San Francisco → Santa Cruz → Big Sur → San Luis Obispo → Santa Barbara → Los Angeles. 5 days, 450 miles. #roadtrip""#)),
        ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.instagram.com/reel/C4nails/")), metadata: LinkMetadata(
            description: #"5,120 likes, 61 comments - mina.example on March 3, 2024: "Chrome French tips on short almond nails 💅 Ask for a milky pink base, a thin tip and chrome on top. #nails #nailart""#)),
        ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.tiktok.com/@example/video/2")), metadata: LinkMetadata(
            description: "Green tile kitchen in a sunny Santa Cruz apartment. Pacific coast light, open shelves and brass handles.")),
        ExtractionPipeline.parse(input: ShareInput(url: URL(string: "https://www.tiktok.com/@example/video/3")), metadata: LinkMetadata(
            description: """
            Brown butter chocolate chip cookies 🍪
            Ingredients: 1 cup butter, 1 cup brown sugar, 2 eggs, 2 1/4 cups flour, 1 tsp baking soda, 2 cups chocolate chips
            Brown the butter and let it cool. Whisk in the sugar and eggs. Fold in the flour, soda and chocolate. Bake at 350°F for 11 minutes.
            """)),
    ]
}

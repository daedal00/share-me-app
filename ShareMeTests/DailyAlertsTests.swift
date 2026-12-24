import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// What gets scheduled, up to where iOS takes over.
@MainActor
final class DailyAlertsTests: XCTestCase {
    private var library: TestLibrary!
    private var coming: Set<UUID> { Set(AppConfig.dailyOffers.map(\.id)).subtracting(DailyPick.kept(AppConfig.dailyOffers).map(\.id)) }

    override func setUp() async throws {
        library = try TestLibrary()
        (AppConfig.dailyPick, AppConfig.dailyOffers, AppConfig.dailyPickTime) = (true, [], DailyPick.usualTime)
    }

    override func tearDown() async throws {
        (AppConfig.dailyPick, AppConfig.dailyOffers) = (false, [])
    }

    @discardableResult
    private func add(_ title: String, link: Bool = false) -> Item {
        let item = Item(createdAt: .now.addingTimeInterval(-30 * 86_400), title: title,
                        sourceURL: link ? URL(string: "https://www.instagram.com/reel/C4x/") : nil, status: .parsed)
        if link { item.platform = .instagram } else { item.rawText = title }
        library.context.insert(item)
        return item
    }

    func testOnlyWhatCanStillBeSuggested() async throws {
        let done = add("Chrome French tips"), planned = add("Photocard binder"), deleted = add("Desk setup"), left = add("Gallery wall")
        add("Reel from Instagram", link: true)
        DailyAlerts.refresh(in: library.context)
        XCTAssertGreaterThanOrEqual(coming.count, 2)

        done.markDone(true)
        planned.plannedFor = .now.addingTimeInterval(86_400)
        library.undoableDelete.delete(deleted, in: library.context)
        DailyAlerts.refresh(in: library.context)
        XCTAssertEqual(coming, [left.id])
        library.undoableDelete.undo()

        AppConfig.dailyPick = false
        DailyAlerts.refresh(in: library.context)
        XCTAssertEqual(coming, [])
    }

    func testKnowsWhenThereIsTooLittleToPickFrom() async throws {
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .nothing)
        for _ in 0..<6 { add("Reel from Instagram", link: true) }
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .nothing, "links nobody would recognize")
        XCTAssertNil(DailyAlerts.example(in: library.context))
        add("Reel from Instagram", link: true).note = "Nails for the wedding"
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .little)
        XCTAssertEqual(DailyAlerts.example(in: library.context)?.title, "Nails for the wedding")
        for number in 1...4 { add("Photocard \(number)") }
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .enough)
    }

    func testAPictureKeptOnThePhoneCounts() async throws {
        let picture = add(InboxEntry.pictureTitle)
        (picture.rawText, picture.platform) = ("", .text)
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .nothing, "its picture is gone")
        picture.imageURLString = Item.ownPicture
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .little)
        XCTAssertEqual(DailyAlerts.example(in: library.context)?.title, "Picture")

        let reel = add("Reel from Instagram", link: true)
        reel.imageURLString = Item.ownPicture
        for number in 1...3 { add("Photocard \(number)") }
        XCTAssertEqual(DailyAlerts.supply(in: library.context), .enough)
    }

    func testSomethingElseIsNotOfferedAgain() async throws {
        let first = add("Chrome French tips"), second = add("Photocard binder")
        AppConfig.dailyOffers = [.init(id: first.id, date: .now.addingTimeInterval(-60))]
        await DailyAlerts.offerAnother(in: library.context)
        XCTAssertEqual(AppConfig.dailyOffers.map(\.id), [first.id, second.id])
        await DailyAlerts.offerAnother(in: library.context)
        XCTAssertEqual(AppConfig.dailyOffers.map(\.id), [first.id, second.id], "nothing left to offer")
    }
}

import SwiftData
import XCTest
import ShareMeKit
@testable import ShareMe

/// Reminders for a collection's date, up to where iOS takes over.
@MainActor
final class CollectionAlertsTests: XCTestCase {
    private var library: TestLibrary!
    private var nails: ItemCollection!
    private let calendar = Calendar.current

    override func setUp() async throws {
        library = try TestLibrary()
        (AppConfig.dailyPick, AppConfig.dailyOffers, AppConfig.dailyPickTime, AppConfig.remindersDue) = (true, [], DailyPick.usualTime, [])
        nails = ItemCollection(name: "Nails")
        library.context.insert(nails)
        for number in 1...6 {
            let item = Item(createdAt: .now.addingTimeInterval(-30 * 86_400), title: "Look \(number)", sourceURL: nil, status: .parsed)
            item.rawText = item.title
            library.context.insert(item)
        }
    }

    override func tearDown() async throws {
        (AppConfig.dailyPick, AppConfig.dailyOffers, AppConfig.remindersDue) = (false, [], [])
    }

    private func day(_ ahead: Int) -> Date { calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: .now))! }

    private func remind(on date: Date) {
        nails.setDate(date, remindAt: nails.reminder(for: date, hasTime: false))
        CollectionAlerts.refresh(in: library.context)
    }

    func testFollowsTheDate() async throws {
        nails.setDate(day(5))
        CollectionAlerts.refresh(in: library.context)
        XCTAssertEqual(AppConfig.remindersDue, [], "a date alone is no reason for an alert")

        remind(on: day(5))
        XCTAssertEqual(AppConfig.remindersDue.map { calendar.startOfDay(for: $0) }, [day(4)])
        remind(on: day(9))
        XCTAssertEqual(AppConfig.remindersDue.map { calendar.startOfDay(for: $0) }, [day(8)])
        nails.setDate(nil)
        CollectionAlerts.refresh(in: library.context)
        XCTAssertNil(nails.remindAt)
        XCTAssertEqual(AppConfig.remindersDue, [])
    }

    func testGoesWithItsCollection() async throws {
        remind(on: day(5))
        let id = nails.id
        library.context.delete(nails)
        XCTAssertTrue(library.saver.save(library.context))
        CollectionAlerts.forget(id, in: library.context)
        XCTAssertEqual(AppConfig.remindersDue, [])
    }

    /// As if it had been set far away: the evening before is another moment here.
    func testMovesToTheClockHere() async throws {
        let here = try XCTUnwrap(nails.reminder(for: day(5), hasTime: false))
        nails.setDate(day(5), remindAt: here.addingTimeInterval(3 * 3_600))
        CollectionAlerts.refresh(in: library.context)
        XCTAssertEqual(nails.remindAt, here)
        XCTAssertEqual(AppConfig.remindersDue, [here])
    }

    /// The only alert on its day.
    func testDailyPickMakesWay() async throws {
        CollectionAlerts.refresh(in: library.context)
        let before = AppConfig.dailyOffers.count
        remind(on: day(2))
        XCTAssertEqual(AppConfig.dailyOffers.count, before - 1)
        nails.setDate(nil)
        CollectionAlerts.refresh(in: library.context)
        XCTAssertEqual(AppConfig.dailyOffers.count, before)
    }

    func testTheSameDateNeverRemindsTwice() async throws {
        let came = Date.now.addingTimeInterval(-60)
        nails.setDate(day(1), remindAt: came)
        XCTAssertEqual(nails.reminder(for: day(1), hasTime: false), came)
        CollectionAlerts.refresh(in: library.context)
        XCTAssertEqual(AppConfig.remindersDue, [])
    }
}

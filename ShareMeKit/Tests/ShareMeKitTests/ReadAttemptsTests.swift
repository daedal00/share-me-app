import XCTest
@testable import ShareMeKit

final class ReadAttemptsTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/reads.json")
    override func tearDown() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    /// Each `ReadAttempts` is a launch. The bad item crashes the app as soon as it's read.
    func testOneBadItemStopsCrashingTheAppAndSparesTheOthers() {
        let bad = UUID(), others = [UUID(), UUID(), UUID()]
        var pending = [others[0], bad, others[1], others[2]], plain: [UUID] = []
        var launches = 0
        while !pending.isEmpty, launches < 10 {
            launches += 1
            let attempts = ReadAttempts(file: file)
            let plan = attempts.plan(for: pending)
            plan.givenUp.forEach { id in attempts.ended(id); plain.append(id); pending.removeAll { $0 == id } }
            plan.together.forEach(attempts.began)
            if plan.together.contains(bad) { continue } // crashed with everything unfinished
            plan.together.forEach { id in attempts.ended(id); pending.removeAll { $0 == id } }
            for id in plan.oneByOne {
                attempts.began(id)
                if id == bad { break } // crashed again, but only this one was being read
                attempts.ended(id)
                pending.removeAll { $0 == id }
            }
        }
        XCTAssertEqual(launches, 3)
        XCTAssertEqual(plain, [bad])
    }

    func testAskingAgainStartsOver() {
        let id = UUID()
        for _ in 0..<5 { ReadAttempts(file: file).began(id) }
        let attempts = ReadAttempts(file: file)
        XCTAssertEqual(attempts.plan(for: [id]).givenUp, [id])
        attempts.ended(id)
        XCTAssertEqual(ReadAttempts(file: file).plan(for: [id]).together, [id])
    }

    func testADamagedFileIsIgnored() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("nonsense".utf8).write(to: file)
        let id = UUID()
        XCTAssertEqual(ReadAttempts(file: file).plan(for: [id]).together, [id])
    }

    func testClosingTheAppIsNoCrash() {
        let id = UUID()
        for _ in 0..<5 {
            let attempts = ReadAttempts(file: file)
            attempts.began(id)
            attempts.pause()
            attempts.pause()
        }
        XCTAssertEqual(ReadAttempts(file: file).plan(for: [id]).together, [id])
    }

    func testCrashesStillCountAroundAPause() {
        let id = UUID()
        ReadAttempts(file: file).began(id) // crashed
        var attempts = ReadAttempts(file: file)
        attempts.began(id)
        attempts.pause() // closed: the earlier crash is remembered
        XCTAssertEqual(ReadAttempts(file: file).plan(for: [id]).oneByOne, [id])

        attempts = ReadAttempts(file: file)
        attempts.began(id)
        attempts.pause()
        attempts.resume() // came back, then crashed
        XCTAssertEqual(ReadAttempts(file: file).plan(for: [id]).givenUp, [id])
    }

    func testReadingThatStartsOrEndsWhilePausedIsCountedOnce() {
        let ends = UUID(), starts = UUID()
        let attempts = ReadAttempts(file: file)
        attempts.began(ends)
        attempts.pause()
        attempts.ended(ends)
        attempts.began(starts)
        attempts.resume()
        let plan = ReadAttempts(file: file).plan(for: [ends, starts])
        XCTAssertEqual(plan.together, [ends])
        XCTAssertEqual(plan.oneByOne, [starts])
    }
}

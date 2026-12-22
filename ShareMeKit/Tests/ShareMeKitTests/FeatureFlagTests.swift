import XCTest
@testable import ShareMeKit

final class FeatureFlagTests: XCTestCase {
    func testWhoWins() {
        var set = FeatureSet()
        XCTAssertTrue(set.isOn(.picks))
        XCTAssertFalse(set.isOn(.suggestions), "ads stay off until someone turns them on")
        set.hosted = [.picks: false, .suggestions: true]
        XCTAssertFalse(set.isOn(.picks))
        XCTAssertTrue(set.isOn(.suggestions))
        set.local = [.picks: true]
        XCTAssertTrue(set.isOn(.picks))
    }

    func testOwnServerCantUnlockPro() throws {
        let reply = try XCTUnwrap(FeatureSet.decodeRemote(Data(#"{"features":{"pro":false,"picks":false}}"#.utf8)))
        var set = FeatureSet(own: reply)
        XCTAssertTrue(set.isOn(.pro), "someone's own server gave away Pro")
        XCTAssertFalse(set.isOn(.picks), "it still decides everything else")
        set.hosted = [.pro: false, .catchUp: false]
        XCTAssertFalse(set.isOn(.pro), "our own service still can")
        XCTAssertTrue(set.isOn(.catchUp))
        set.own = [.pro: true]
        XCTAssertFalse(set.isOn(.pro))
    }

    func testDecoding() {
        let config = Data(#"{"features":{"catchUp":false,"fromTheFuture":true,"pro":"no"},"other":1}"#.utf8)
        XCTAssertEqual(FeatureSet.decodeRemote(config), [.catchUp: false])
        XCTAssertEqual(FeatureSet.decodeRemote(Data(#"{"features":{}}"#.utf8)), [:])
        XCTAssertNil(FeatureSet.decodeRemote(Data("<html>".utf8)))
        XCTAssertNil(FeatureSet.decodeRemote(Data(#"{"error":"x"}"#.utf8)))
    }
}

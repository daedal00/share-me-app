import XCTest
@testable import ShareMeKit

final class FeatureFlagTests: XCTestCase {
    func testWhoWins() {
        var set = FeatureSet()
        XCTAssertTrue(set.isOn(.playPosts))
        XCTAssertFalse(set.isOn(.suggestions), "ads stay off until someone turns them on")
        set.hosted = [.playPosts: false, .suggestions: true]
        XCTAssertFalse(set.isOn(.playPosts))
        XCTAssertTrue(set.isOn(.suggestions))
        set.local = [.playPosts: true]
        XCTAssertTrue(set.isOn(.playPosts))
    }

    /// What someone gets from the App Store before our service has said anything, or if there isn't one.
    func testReleaseDefaults() {
        let release = FeatureSet(build: .release)
        XCTAssertEqual(Feature.allCases.filter { !release.isOn($0) }, 
                       [.picks, .planning, .catchUp, .weeklyReminder, .dailyPick, .groceries, .instagram, .instagramImport, .pro, .welcomeOffer, .suggestions, .sharedCollections])
        XCTAssertFalse(FeatureSet(build: .release, hosted: [.interests: false]).isOn(.interests), "it can still be turned off")
        XCTAssertEqual(FeatureSet(), release, "forgetting to say which build it is must not turn anything on")
        XCTAssertEqual(Feature.allCases.filter { !FeatureSet(build: .development).isOn($0) }, [.welcomeOffer, .suggestions, .sharedCollections])
    }

    func testOnlyOurServiceTurnsThemOnInRelease() {
        for feature in [Feature.instagram, .pro, .welcomeOffer, .suggestions, .sharedCollections] {
            XCTAssertFalse(FeatureSet(build: .release, own: [feature: true]).isOn(feature), feature.rawValue)
            XCTAssertTrue(FeatureSet(build: .release, hosted: [feature: true]).isOn(feature), feature.rawValue)
            XCTAssertTrue(FeatureSet(build: .release, hosted: [feature: true], own: [:]).isOn(feature), feature.rawValue)
        }
        // Their server may not have Instagram set up.
        XCTAssertFalse(FeatureSet(build: .release, hosted: [.instagram: true], own: [.instagram: false]).isOn(.instagram))
    }

    /// Reading a file on the phone needs nothing from our service, so anyone's own server may turn it on.
    func testBringingSavesWaitsInRelease() {
        XCTAssertTrue(FeatureSet(build: .release, hosted: [.instagramImport: true]).isOn(.instagramImport))
        XCTAssertTrue(FeatureSet(build: .release, own: [.instagramImport: true]).isOn(.instagramImport))
    }

    func testSharingNeedsCollections() {
        XCTAssertTrue(FeatureSet(hosted: [.sharedCollections: true]).isOn(.sharedCollections))
        XCTAssertFalse(FeatureSet(hosted: [.sharedCollections: true, .collections: false]).isOn(.sharedCollections))
        XCTAssertFalse(FeatureSet(hosted: [.sharedCollections: true], own: [.sharedCollections: false]).isOn(.sharedCollections))
    }

    func testOwnServerCantUnlockPro() throws {
        let reply = try XCTUnwrap(FeatureSet.decodeRemote(Data(#"{"features":{"pro":false,"picks":false}}"#.utf8)))
        var set = FeatureSet(build: .development, own: reply)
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

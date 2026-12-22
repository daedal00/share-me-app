import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import XCTest
@testable import ShareMeKit

/// Stands in for the internet: nothing here leaves the machine. A page's `end` is where following it finished.
private final class FakeWeb: URLProtocol {
    struct Page {
        var status = 200
        var end: String?
        var body = ""
        var type = "text/html"
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var pages: [String: Page] = [:]
    nonisolated(unsafe) private static var seen: [URLRequest] = []

    static func fetcher(_ pages: [String: Page]) -> MetadataFetcher {
        lock.withLock { (self.pages, seen) = (pages, []) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeWeb.self]
        return MetadataFetcher(timeout: 5, session: URLSession(configuration: configuration))
    }

    static var requests: [URLRequest] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let address = request.url!.absoluteString
        let page = Self.lock.withLock { () -> Page? in
            Self.seen.append(request)
            return Self.pages.first { address.hasPrefix($0.key) }?.value
        }
        guard let page else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let response = HTTPURLResponse(url: URL(string: page.end ?? address)!, statusCode: page.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": page.type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(page.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func url(_ text: String) -> URL { URL(string: text)! }

final class HonestReadingTests: XCTestCase {
    private func read(_ link: String, text: String? = nil, _ pages: [String: FakeWeb.Page]) async -> ParsedItem {
        await ExtractionPipeline(fetcher: FakeWeb.fetcher(pages)).extract(ShareInput(url: url(link), text: text))
    }

    // MARK: Who's asking

    func testEveryRequestUsesTheAppsOwnName() async {
        for link in ["https://www.instagram.com/reel/C4x/", "https://www.tiktok.com/@a/video/12", "https://x.com/a/status/1",
                     "https://www.pinterest.com/pin/1/", "https://youtu.be/abc", "https://food.example/orzo"] {
            _ = await read(link, ["https://": .init(body: "<title>Hi</title>")])
            XCTAssertFalse(FakeWeb.requests.isEmpty)
            for request in FakeWeb.requests { XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ShareMe/1.0", link) }
        }
    }

    func testARefusalIsNotRetriedUnderAnotherName() async {
        let item = await read("https://www.instagram.com/reel/C4x/", ["https://www.instagram.com/": .init(status: 403, body: "<title>Denied</title>")])
        XCTAssertEqual(FakeWeb.requests.count, 1)
        XCTAssertEqual(item.title, "Reel from Instagram")
    }

    /// The app tries again later only when that could help.
    func testARefusalIsFinalAndAnOutageIsNot() async {
        func isFinal(_ pages: [String: FakeWeb.Page], _ link: String = "https://www.instagram.com/reel/C4x/") async -> Bool {
            await ExtractionPipeline(fetcher: FakeWeb.fetcher(pages)).read(ShareInput(url: url(link))).isFinal
        }
        for (status, final) in [403: true, 404: true, 429: false, 503: false] {
            let answer = await isFinal(["https://": .init(status: status)])
            XCTAssertEqual(answer, final, "\(status)")
        }
        let offline = await isFinal([:]), gone = await isFinal(["https://": .init(status: 404)], "https://food.example/orzo")
        XCTAssertFalse(offline)
        XCTAssertTrue(gone)
    }

    // MARK: When a site says nothing

    func testLoginPageLeavesAUsefulSave() async {
        let wall = FakeWeb.Page(end: "https://www.instagram.com/accounts/login/?next=%2Freel%2FC4x%2F", body: """
            <title>Login • Instagram</title><meta property="og:image" content="https://static.cdninstagram.com/logo.png">
            <meta property="og:description" content="Welcome back to Instagram. Sign in to check out what your friends have been sharing.">
            """)
        let item = await read("https://www.instagram.com/reel/C4x/?igsh=anna", ["https://www.instagram.com/": wall])
        XCTAssertEqual(item.title, "Reel from Instagram")
        XCTAssertEqual(item.rawText, "")
        XCTAssertNil(item.imageURL)
        XCTAssertEqual(item.category, .idea)
        XCTAssertNotNil(PostEmbed(for: item.sourceURL), "it can still be watched")
        XCTAssertTrue(ReadQuality.needsCaption(item))
    }

    func testTextThatCameWithTheShareIsKept() async {
        let text = "Miso noodles\nIngredients\n8 oz spaghetti\n2 tbsp white miso"
        let item = await read("https://www.instagram.com/reel/C4x/", text: text, ["https://www.instagram.com/": .init(status: 429)])
        XCTAssertEqual(item.rawText, text)
        XCTAssertEqual(item.details.recipe?.ingredients.count, 2)
        XCTAssertFalse(ReadQuality.needsCaption(item))
    }

    func testSlogansAreNotCaptionsAndDoNotReplaceRealOnes() async {
        let page = FakeWeb.Page(body: """
            <meta property="og:title" content="TikTok - Make Your Day"><meta property="og:image" content="https://tiktok.example/logo.png">
            <meta property="og:description" content="TikTok - trends start here. On a device or on the web, viewers can watch and discover millions of personalized short videos.">
            """)
        let bare = await read("https://www.tiktok.com/@a/video/12", ["https://www.tiktok.com/@a": page])
        XCTAssertEqual(bare.title, "Video from TikTok")
        XCTAssertEqual(bare.rawText, "")
        XCTAssertNil(bare.imageURL)
        let captioned = await read("https://www.tiktok.com/@a/video/12", [
            "https://www.tiktok.com/@a": page,
            "https://www.tiktok.com/oembed": .init(body: #"{"title":"Banana pancakes","thumbnail_url":"https://t.example/x.jpg"}"#, type: "application/json"),
        ])
        XCTAssertEqual(captioned.rawText, "Banana pancakes")
        XCTAssertEqual(captioned.imageURL?.absoluteString, "https://t.example/x.jpg")
    }

    func testLoginTitles() {
        for title in ["Login • Instagram", "Log in | TikTok", "Sign up to see more", "Log into Instagram", "Instagram • Log in or sign up", "- YouTube"] {
            XCTAssertTrue(CaptionCleaner.isGenericTitle(title), title)
        }
        for title in ["How to unclog in minutes", "Login free wifi cafés", "Design upgrades"] {
            XCTAssertFalse(CaptionCleaner.isGenericTitle(title), title)
        }
    }

    func testTitlesWhenNothingIsKnown() {
        let titles = ["https://www.instagram.com/p/a/": "Post from Instagram", "https://www.instagram.com/share/reel/a": "Reel from Instagram",
                      "https://vm.tiktok.com/a": "Post from TikTok", "https://youtu.be/a": "Video from YouTube", "https://x.com/a/status/1": "Post from X",
                      "https://www.food.example/a": "food.example"]
        for (link, title) in titles { XCTAssertEqual(ExtractionPipeline.placeholderTitle(for: url(link)), title) }
    }

    func testCaptionIsAskedForOnlyWhenItWouldHelp() {
        func needs(_ link: String?, _ text: String?) -> Bool {
            ReadQuality.needsCaption(ExtractionPipeline.parse(input: ShareInput(url: link.map(url), text: text), metadata: nil))
        }
        XCTAssertTrue(needs("https://www.instagram.com/reel/a", nil))
        XCTAssertTrue(needs("https://www.instagram.com/reel/a", "best recipe ever #recipe"))
        XCTAssertFalse(needs("https://www.instagram.com/reel/a", "Best tacos in LA 📍 Sonoratown, 208 E 8th St, Los Angeles"))
        XCTAssertFalse(needs(nil, "wow"), "there's no post to get a caption from")
    }

    // MARK: Links that have to be followed

    func testLinksThatDoNotNameAPostYet() {
        for link in ["https://vm.tiktok.com/ZM1/", "https://vt.tiktok.com/ZS2/", "https://www.tiktok.com/t/ZT3/", "https://www.instagram.com/share/reel/BAx/",
                     "https://www.instagram.com/share/p/BAx", "https://pin.it/abc", "https://food.example/a"] {
            XCTAssertFalse(PostIdentity.namesPost(url(link)), link)
            XCTAssertNil(PostEmbed(for: url(link)), link)
            XCTAssertNil(PostIdentity.postURL(url(link)), link)
        }
        XCTAssertEqual(PostIdentity.key(for: url("https://www.tiktok.com/@/video/12?_t=1")), "tiktok:12")
        XCTAssertEqual(PostIdentity.key(for: url("https://m.tiktok.com/v/12.html")), "tiktok:12")
    }

    func testOnlyAPostsOwnPathNamesIt() {
        for link in ["https://www.youtube.com/@attacker?v=VICTIM", "https://www.youtube.com/redirect?v=VICTIM", "https://youtu.be/a/VICTIM",
                     "https://www.instagram.com/p/VICTIM/../../p/ATTACKER/", "https://www.instagram.com/p/VICTIM/more", "https://www.tiktok.com/@a/video/1/../../@b",
                     "https://x.com/a/status/1/../../b", "https://www.pinterest.com/pin/1/../../b", "https://www.pinterest.com/b/pin/1"] {
            XCTAssertFalse(PostIdentity.namesPost(url(link)), link)
            XCTAssertNil(PostEmbed(for: url(link)), link)
        }
        for (link, key) in ["https://x.com/a/status/1/photo/2": "x:1", "https://www.pinterest.com/pin/1/sent/?x=1": "pinterest:1",
                            "https://www.pinterest.com/pin/lemon-orzo--12/": "pinterest:12", "https://www.instagram.com/reel/C4x/embed/captioned/": "instagram:C4x"] {
            XCTAssertEqual(PostIdentity.key(for: url(link)), key)
        }
    }

    func testARemovedPostIsNotReadFromWhereItLeads() async {
        let item = await read("https://www.instagram.com/reel/GONE/", ["https://www.instagram.com/":
            .init(end: "https://www.instagram.com/someone/", body: #"<meta property="og:description" content="Someone's profile">"#)])
        XCTAssertEqual(item.rawText, "")
        XCTAssertEqual(item.title, "Reel from Instagram")
    }

    func testAFollowedLinkIsThePostItLedTo() async {
        let caption = FakeWeb.Page(body: #"{"title":"Best tacos in LA 📍 Sonoratown, 208 E 8th St, Los Angeles"}"#, type: "application/json")
        for link in ["https://vm.tiktok.com/ZM1/", "https://vt.tiktok.com/ZM1/", "https://www.tiktok.com/t/ZM1/", "https://short.example/ZM1"] {
            let item = await read(link, [link: .init(end: "https://www.tiktok.com/@a/video/12?_t=x&sec_user_id=anna"), "https://www.tiktok.com/oembed": caption])
            XCTAssertEqual(item.sourceURL?.absoluteString, "https://www.tiktok.com/@a/video/12", "nothing that names the sharer is kept")
            XCTAssertEqual(PostIdentity.key(for: item.sourceURL), PostIdentity.key(for: url("https://www.tiktok.com/@a/video/12")))
            XCTAssertNotNil(PostEmbed(for: item.sourceURL))
            XCTAssertEqual(item.platform, .tiktok)
            XCTAssertEqual(item.title, "Sonoratown")
            XCTAssertTrue(FakeWeb.requests.last!.url!.absoluteString.hasSuffix("url=https%3A%2F%2Fwww%2Etiktok%2Ecom%2F%40a%2Fvideo%2F12"), "oEmbed is asked about the post")
        }
    }

    func testTheLoginPageStillSaysWhichPost() async {
        let item = await read("https://www.instagram.com/share/reel/BAx/", ["https://www.instagram.com/share/":
            .init(status: 200, end: "https://www.instagram.com/accounts/login/?next=https%3A%2F%2Fwww.instagram.com%2Freel%2FC4x%2F%3Figsh%3Danna", body: "<title>Login</title>")])
        XCTAssertEqual(item.sourceURL?.absoluteString, "https://www.instagram.com/reel/C4x/")
        XCTAssertEqual(item.title, "Reel from Instagram")
        // Only the same site's own login page is believed.
        XCTAssertNil(PostIdentity.followed(to: url("https://evil.example/login?next=https://www.instagram.com/reel/C4x/")))
        XCTAssertNil(PostIdentity.followed(to: url("https://www.instagram.com/accounts/login/?next=//evil.example/reel/C4x/")))
        XCTAssertNil(PostIdentity.followed(to: url("https://www.instagram.com/chef/?next=/reel/C4x/")))
    }

    func testAShortLinkThatCannotBeFollowedIsStillSaved() async {
        let item = await read("https://vm.tiktok.com/ZM1/", text: "watch this", [:])
        XCTAssertEqual(item.sourceURL?.absoluteString, "https://vm.tiktok.com/ZM1/")
        XCTAssertEqual(item.platform, .tiktok)
        XCTAssertEqual(item.rawText, "watch this")
    }

    func testARefusedShortLinkStillNamesThePost() async {
        let item = await read("https://vm.tiktok.com/ZM1/", ["https://vm.tiktok.com/": .init(status: 403, end: "https://www.tiktok.com/@a/video/12")])
        XCTAssertEqual(PostIdentity.key(for: item.sourceURL), "tiktok:12")
        XCTAssertEqual(item.title, "Video from TikTok")
    }

    func testPostAddressKeepsOnlyWhatNamesThePost() {
        XCTAssertEqual(PostIdentity.postURL(url("http://www.youtube.com/watch?list=mine&v=abc&t=3#x"))?.absoluteString, "https://www.youtube.com/watch?v=abc")
        XCTAssertEqual(PostIdentity.postURL(url("https://www.instagram.com/reel/C4x/?igsh=1"))?.absoluteString, "https://www.instagram.com/reel/C4x/")
    }
}

final class AIPermissionTests: XCTestCase {
    private let own = AIReader.ownServer(URL(string: "https://reader.example/api")!)

    func testNothingIsAllowedUntilSomeoneSaysYes() {
        var permission = AIPermission()
        XCTAssertFalse(permission.isAllowed(.shareMe))
        XCTAssertFalse(permission.isAnswered(.shareMe))
        permission.answer(false, for: .shareMe)
        XCTAssertFalse(permission.isAllowed(.shareMe))
        XCTAssertTrue(permission.isAnswered(.shareMe))
        permission.answer(true, for: .shareMe)
        XCTAssertTrue(AIPermission(answers: permission.answers).isAllowed(.shareMe), "survives being stored")
    }

    func testAYesIsOnlyForTheServerItWasGivenFor() {
        var permission = AIPermission()
        permission.answer(true, for: .shareMe)
        XCTAssertFalse(permission.isAnswered(own))
        permission.answer(true, for: own)
        XCTAssertFalse(permission.isAnswered(.ownServer(URL(string: "https://other.example")!)))
    }

    func testTheQuestionNamesWhoReadsIt() {
        for reader in [AIReader.shareMe, own] {
            let question = AIQuestion(for: reader)
            XCTAssertTrue(question.who.contains("Claude") && question.who.contains("Anthropic"))
            XCTAssertTrue(question.what.contains("link") && question.what.contains("text"))
        }
        XCTAssertTrue(AIQuestion(for: own).who.contains("reader.example"))
        XCTAssertFalse(AIQuestion(for: own).who.contains("App Store"), "someone's own server gets no App Store proof")
    }
}

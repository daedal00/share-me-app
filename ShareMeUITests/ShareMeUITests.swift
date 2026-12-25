import StoreKitTest
import XCTest

/// Walks the main flows on a seeded library and saves screenshots for visual review.
/// Set `TEST_RUNNER_SCREENSHOT_DIR` when running xcodebuild to write PNGs to disk.
final class ShareMeUITests: XCTestCase {
    /// How a card's label starts.
    private static let kinds = ["Recipe", "Place", "Shopping", "Trip", "Idea"]
    private var app: XCUIApplication!
    /// The library's title. The app's own name is only there while it's empty.
    private static let library = "Your saves"
    private static let emptyTitle = "Share it here. Find it later."

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    /// What was on screen when a test failed, next to the other pictures.
    override func record(_ issue: XCTIssue) {
        snapshot("failed-" + name.filter { $0.isLetter || $0.isNumber })
        print("XCTest issue recorded, failed or not: \(name): \(issue.compactDescription)")
        super.record(issue)
    }

    private func launch(seeded: Bool, dark: Bool = false) {
        app.launchArguments = ["-uiTesting"] + (seeded ? ["-seedSampleData"] : []) + (dark ? ["-forceDarkMode"] : [])
        app.launch()
    }

    private func snapshot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func testEmptyStateAndAddLink() {
        launch(seeded: false)
        XCTAssertTrue(app.staticTexts[Self.emptyTitle].waitForExistence(timeout: 5))
        snapshot("01-empty")

        app.buttons["emptyAddButton"].tap()
        let field = app.textFields["addLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("Ingredients: 2 eggs, 1 avocado, chili flakes. Toast the bread and smash the avocado on top.")
        snapshot("02-add-link")
        app.buttons["confirmAddButton"].tap()

        // The new item appears in the grid and gets categorized.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recipe:'")).firstMatch.waitForExistence(timeout: 10))
        snapshot("03-after-add")
    }

    func testLibraryAndDetails() {
        launch(seeded: true)
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("10-library")

        // Recipe detail
        openCard("Recipe: One-pan")
        XCTAssertTrue(app.staticTexts["Ingredients"].waitForExistence(timeout: 3))
        snapshot("11-recipe")
        let orzo = app.buttons.matching(NSPredicate(format: "label CONTAINS '1 cup orzo'")).firstMatch
        revealInItem(orzo)
        orzo.tap()
        app.swipeUp()
        snapshot("12-recipe-steps")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Filter to places
        let places = button(beginning: "Places")
        reveal(button(beginning: "All"))
        places.tap()
        sleep(1)
        snapshot("13-places-filter")
        openCard("Place:")
        XCTAssertTrue(app.buttons["Directions"].waitForExistence(timeout: 3))
        sleep(2)
        snapshot("14-place")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Places'")).firstMatch.swipeRight() // "All" has scrolled off
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All'")).firstMatch.tap()
        openCard("Trip:")
        XCTAssertTrue(app.staticTexts["Route"].waitForExistence(timeout: 3))
        snapshot("15-trip")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openCard("Shopping:")
        sleep(1)
        snapshot("16-product")
    }

    func testShareSheet() {
        app.launchArguments = ["-uiTesting", "-previewShareSheet"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["whatIsIt"].exists, "it has a name")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'share a screenshot'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Don’t Save"].exists, "it’s stored, and this takes it back")
        snapshot("30-share-sheet")
        let place = app.buttons["Place"]
        place.tap()
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: place)
        wait(for: [selected], timeout: 3)
        XCTAssertFalse(app.buttons["Idea"].isSelected)
        snapshot("31-share-sheet-recategorized")
    }

    private static let largestText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    /// A build that lost its App Group says so: when the app opens, and in the share sheet, which never says "Saved".
    func testWithoutAnAppGroupNothingLooksSaved() {
        for (mode, size) in [("light", [String]()), ("large", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-noAppGroup"] + size
            app.launch()
            XCTAssertTrue(app.alerts["Can’t Get Shares"].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("120-sharing-broken-\(mode)")

            app.launchArguments = ["-uiTesting", "-noAppGroup", "-previewShareSheet", "-onlyALink"] + size
            app.launch()
            XCTAssertTrue(app.staticTexts["Couldn’t Save"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.staticTexts["Saved"].exists)
            sleep(1)
            snapshot("121-share-no-group-\(mode)")
        }
    }

    /// A save that fails says why, never that there was nothing to save.
    func testAFailedShareSaysWhyAndOffersAnotherTry() {
        for (mode, size) in [("light", [String]()), ("large", Self.largestText)] {
            for (argument, shot) in [("-shareFails", "122-share-unwritable"), ("-phoneFull", "123-share-phone-full")] {
                app.launchArguments = ["-uiTesting", "-previewShareSheet", argument] + size
                app.launch()
                XCTAssertTrue(app.staticTexts["Couldn’t Save"].waitForExistence(timeout: 5))
                XCTAssertFalse(app.staticTexts["Nothing to Save"].exists)
                let again = app.buttons["Try Again"]
                XCTAssertTrue(again.waitForExistence(timeout: 3))
                sleep(1)
                snapshot("\(shot)-\(mode)")
                for _ in 0..<3 where !again.isHittable { app.swipeUp() }
                XCTAssertTrue(again.isHittable)
                if argument == "-shareFails" {
                    again.tap()
                    XCTAssertTrue(app.staticTexts["Couldn’t Save"].waitForExistence(timeout: 5), "it still can’t be written")
                }
            }
        }
    }

    /// A screenshot's own words stay clear of ours: "Saved" and the name are below the picture.
    func testAScreenshotsWordsAreNotWrittenOver() {
        for (mode, extra) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-previewShareSheet", "-shareScreenshot"] + extra
            app.launch()
            let saved = app.staticTexts["Saved"], back = app.buttons["Don’t Save"]
            XCTAssertTrue(saved.waitForExistence(timeout: 10))
            sleep(2)
            snapshot("share-screenshot-\(mode)")
            // The picture's height, from the top of the sheet.
            XCTAssertGreaterThan(saved.frame.minY, back.frame.minY + 220, mode)
            app.swipeUp()
            sleep(1)
            snapshot("share-screenshot-\(mode)-scrolled")
        }
    }

    /// Each picture is a save of its own, and the sheet says how many there are.
    func testSharingSeveralPictures() {
        for (mode, size) in [("light", [String]()), ("large", Self.largestText)] {
            for (argument, shot, line, count) in [("-sharePictures", "124-share-pictures", "Saved", 3),
                                                  ("-onePictureFails", "125-share-one-missed", "2 of 3 saved", 2)] {
                app.launchArguments = ["-uiTesting", "-previewShareSheet", argument] + size
                app.launch()
                XCTAssertTrue(app.staticTexts[line].waitForExistence(timeout: 10))
                XCTAssertFalse(app.textFields["whatIsIt"].exists, "one name wouldn’t fit them all")
                XCTAssertTrue(app.staticTexts["\(count) pictures"].exists)
                XCTAssertTrue(app.staticTexts["Save all as"].exists)
                XCTAssertTrue(app.staticTexts["Note for all"].exists)
                if count == 2 { XCTAssertTrue(text(containing: "to see which one is missing, then share it again").exists) }
                sleep(1)
                snapshot("\(shot)-\(mode)")
                guard size.isEmpty else { continue }
                app.buttons["Done"].firstMatch.tap()
                XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
                let cards = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Picture'"))
                XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
                sleep(1)
                snapshot("\(shot)-library")
                XCTAssertGreaterThanOrEqual(cards.count, count)
            }
        }
    }

    /// One tap chooses a collection, a second takes it back, and neither the name nor Done moves away for it.
    func testSharingIntoACollection() {
        for (mode, extra) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("large", Self.largestText)] {
            for (argument, shot) in [("", "126-share-collection-link"), ("-sharePictures", "127-share-collection-pictures"), ("-onlyALink", "128-share-collection-name")] {
                app.launchArguments = ["-uiTesting", "-sampleCollections", "-previewShareSheet"] + (argument.isEmpty ? [] : [argument]) + extra
                app.launch()
                XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 10))
                let done = app.buttons["Done"].firstMatch, nails = app.buttons["Nails"]
                XCTAssertTrue(done.isHittable)
                if argument == "-onlyALink", mode != "large" { XCTAssertTrue(app.textFields["whatIsIt"].isHittable) }
                let heading = app.staticTexts[argument == "-sharePictures" ? "Add all to a collection" : "Add to a collection"]
                sleep(1)
                snapshot("\(shot)-\(mode)-top")
                // In a row, all of them and the note's heading are above Done as the sheet opens.
                if mode != "large", argument != "-onlyALink" {
                    for name in ["Highway 1", "K-pop photocards", "Nails"] {
                        let choice = app.buttons[name]
                        XCTAssertLessThanOrEqual(choice.frame.maxY, done.frame.minY, name)
                        XCTAssertGreaterThanOrEqual(choice.frame.height, 44, name)
                    }
                    XCTAssertLessThanOrEqual(app.staticTexts[argument == "-sharePictures" ? "Note for all" : "Note"].frame.maxY, done.frame.minY)
                }
                for _ in 0..<6 where !nails.exists || !nails.isHittable || nails.frame.maxY > done.frame.minY { app.swipeUp() }
                XCTAssertTrue(heading.exists)
                XCTAssertFalse(nails.isSelected)
                nails.tap()
                wait(for: [expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: nails)], timeout: 3)
                sleep(1)
                snapshot("\(shot)-\(mode)")
                XCTAssertTrue(done.isHittable)
                XCTAssertLessThanOrEqual(nails.frame.maxX, app.frame.maxX, "the chosen one is all in view")
                guard argument == "-onlyALink", mode == "light" else { continue }
                nails.tap()
                wait(for: [expectation(for: NSPredicate(format: "isSelected == false"), evaluatedWith: nails)], timeout: 3)
                nails.tap()
                done.tap()
                let collection = button(beginning: "Nails")
                reveal(collection)
                collection.tap()
                XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
                sleep(1)
                snapshot("129-share-collection-arrived")
                XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Instagram' OR label CONTAINS 'instagram'")).firstMatch.waitForExistence(timeout: 5))
            }
        }
    }

    /// The order is the share sheet's, and it changes only when Home is next shown, never under a finger.
    func testHomeShowsTheCollectionUsedLastFirst() {
        launch("-sampleCollections", "-previewShareSheet", "-sharePictures")
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 10))
        let nails = button(beginning: "Collection: Nails"), trip = button(beginning: "Collection: Highway 1")
        app.buttons["Nails"].tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        XCTAssertTrue(nails.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertGreaterThan(nails.frame.minX, trip.frame.minX, "Home was already on screen")
        XCUIDevice.shared.press(.home)
        app.activate()
        wait(for: [expectation(for: NSPredicate { _, _ in nails.frame.minX < trip.frame.minX }, evaluatedWith: nil)], timeout: 5)
        snapshot("home-used-last-first")
    }

    /// The tabs are how to look through everything, so the floating bar doesn't cover them when Home opens.
    func testHomeShowsItsTabsAtFirstView() {
        launch("-sampleCollections")
        let tab = button(beginning: "All"), search = app.buttons["searchButton"], day = app.staticTexts["collectionDay"]
        func check(_ name: String) {
            XCTAssertTrue(tab.waitForExistence(timeout: 5))
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            sleep(1)
            snapshot("home-tabs-\(name)")
            XCTAssertLessThanOrEqual(tab.frame.maxY, search.frame.minY, "\(name): \(tab.frame) \(search.frame)")
        }
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["startCollection"].label, "Start a Collection")
        check("near")
        app.buttons["Not Now"].firstMatch.tap()
        XCTAssertTrue(day.waitForNonExistence(timeout: 5))
        check("later")
    }

    /// Without a collection there's no row.
    func testNoCollectionNoRowInTheShareSheet() {
        launch("-previewShareSheet", "-onlyALink")
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Add to a collection"].exists)
    }

    private func shareOnlyALink(_ arguments: String...) -> XCUIElement {
        app.launchArguments = ["-uiTesting", "-previewShareSheet", "-onlyALink"] + arguments
        app.launch()
        let name = app.textFields["whatIsIt"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        return name
    }

    /// Nothing says what a link is about, so the sheet asks, and what they say is what it's called.
    func testNamingAShareThatIsOnlyALink() {
        let name = shareOnlyALink()
        XCTAssertTrue(app.staticTexts["What is it?"].exists)
        XCTAssertTrue(app.staticTexts["Or share a screenshot of it. Olmi can search what’s in the picture."].exists, "a way that needs no typing")
        XCTAssertFalse(app.keyboards.firstMatch.exists, "it can be left alone")
        XCTAssertTrue(app.buttons["Done"].firstMatch.isEnabled)
        XCTAssertLessThan(name.frame.minY, app.buttons["Place"].frame.minY, "the name comes first")
        sleep(1)
        snapshot("110-what-is-it")
        for _ in 0..<2 where !name.isHittable { app.swipeUp() }
        name.tap()
        name.typeText("Zebra nails\n")
        app.buttons["Done"].firstMatch.tap()
        reveal(button(beginning: "Idea: Zebra nails"))
        XCTAssertFalse(app.buttons["nameIt"].exists)
        for _ in 0..<4 { app.swipeDown() }
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("zebra")
        XCTAssertTrue(button(beginning: "Idea: Zebra nails").waitForExistence(timeout: 5))
    }

    /// The sheet says "Saved", so a name typed into it is there without Done.
    func testSwipingTheShareSheetAwayKeepsTheName() {
        let name = shareOnlyALink()
        for _ in 0..<2 where !name.isHittable { app.swipeUp() }
        name.tap()
        name.typeText("Zebra nails")
        // By the top of the sheet, all the way down.
        app.buttons["Don’t Save"].coordinate(withNormalizedOffset: CGVector(dx: 2.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        // The app takes shares in when it comes back to the screen.
        XCUIDevice.shared.press(.home)
        app.activate()
        reveal(button(beginning: "Idea: Zebra nails"))
    }

    /// Done needs no answer. The library asks again, in one tap.
    func testNamingItLater() {
        _ = shareOnlyALink()
        app.buttons["Done"].firstMatch.tap()
        let later = app.buttons["nameIt"].firstMatch
        reveal(later)
        sleep(1)
        snapshot("111-name-it")
        later.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.alerts["Name It"].exists)
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Instagram, saved'")).firstMatch.exists, "which one it is")
        field.tap()
        field.typeText("Zebra nails")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(button(beginning: "Idea: Zebra nails").waitForExistence(timeout: 5))
        XCTAssertTrue(later.waitForNonExistence(timeout: 3))
    }

    func testNamingInTheDark() { photographNaming("dark", "-forceDarkMode") }
    func testNamingWithLargeText() { photographNaming("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL") }

    private func photographNaming(_ mode: String, _ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-previewShareSheet", "-onlyALink"] + arguments
        app.launch()
        let name = app.textFields["whatIsIt"], done = app.buttons["Done"].firstMatch
        for _ in 0..<4 where !name.exists || !name.isHittable { app.swipeUp() }
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        sleep(1)
        snapshot("112-what-is-it-\(mode)")
        done.tap()
        reveal(app.buttons["nameIt"].firstMatch)
        sleep(1)
        snapshot("113-name-it-\(mode)")
    }

    /// Thirty links with nothing to go by have a tab of their own, and can be named a few at a time.
    func testTheTabForSavesWithoutAName() {
        // As in a release, where bringing in Instagram's file is off.
        launch("-sampleLinks", "-features", "instagramImport=off")
        let tab = button(beginning: "No name yet")
        reveal(tab)
        XCTAssertEqual(tab.label, "No name yet, 30")
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        sleep(1)
        snapshot("120-no-name-yet")
        few.tap()
        let field = app.textFields["nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Zebra nails\n")
        app.navigationBars["2 of 8"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["No name yet, 29"].waitForExistence(timeout: 5))
    }

    /// A swipe closes the sheet as Done does: what's typed is kept.
    func testSwipingNamingAwayKeepsWhatWasTyped() {
        openNaming()
        app.textFields["nameField"].typeText("Zebra nails")
        let bar = app.navigationBars["1 of 8"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(app.textFields["nameField"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["No name yet, 29"].waitForExistence(timeout: 5))
    }

    /// Once the name is saved the button says "Skip" where "Save Name" was, and the second tap isn't meant for it.
    func testASecondQuickTapOnSaveNameSkipsNothing() {
        openNaming()
        app.textFields["nameField"].typeText("Zebra nails")
        let save = app.buttons["nextToName"]
        save.doubleTap()
        XCTAssertTrue(app.navigationBars["2 of 8"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["3 of 8"].waitForExistence(timeout: 2))
        // A tap of its own still skips.
        XCTAssertEqual(save.label, "Skip")
        save.tap()
        XCTAssertTrue(app.navigationBars["3 of 8"].waitForExistence(timeout: 5))
    }

    // MARK: Several pictures, and naming them

    /// "+" takes several pictures at once, as a collection does.
    func testSeveralPicturesFromPlus() {
        addSeveralPicturesFromPlus()
        XCTAssertTrue(app.staticTexts["4 added. Name them to find them more easily."].waitForExistence(timeout: 20))
        XCTAssertFalse(app.textFields["addLinkField"].exists)
        app.buttons["closePictures"].tap()
        XCTAssertTrue(app.staticTexts["4 added. Name them to find them more easily."].waitForNonExistence(timeout: 5))
    }

    /// "Name Them" goes through just these, and then only those still without a name.
    func testNamingThePicturesJustAdded() {
        addSeveralPicturesFromPlus()
        let name = app.buttons["nameThem"]
        XCTAssertTrue(name.waitForExistence(timeout: 30))
        name.tap()
        XCTAssertTrue(app.navigationBars["1 of 4"].waitForExistence(timeout: 5))
        let field = app.textFields["nameField"]
        field.tap()
        field.typeText("Zebra nails\n")
        app.navigationBars["2 of 4"].buttons["Done"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        XCTAssertTrue(app.navigationBars["1 of 3"].waitForExistence(timeout: 5))
    }

    private func addSeveralPicturesFromPlus() {
        // Thirty links without a name are there already, and aren't among "these".
        launch("-sampleLinks", "-samplePhotos", "-features", "instagramImport=off")
        app.buttons["addButton"].tap()
        let choose = app.buttons["choosePicture"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.tap()
    }

    /// "Add Screenshots" says at the end how many have words, and offers to name the ones without.
    func testAddingScreenshots() { photographScreenshots("light") }
    func testDesignScreenshotsDark() { photographScreenshots("dark", "-forceDarkMode") }
    func testDesignScreenshotsLargestText() { photographScreenshots("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    private func photographScreenshots(_ mode: String, _ arguments: String...) {
        let start = ["-uiTesting", "-sampleLinks", "-samplePhotos", "-features", "instagramImport=off"] + arguments
        let add = app.buttons["addScreenshots"]
        for paused in [true, false] {
            app.launchArguments = start + (paused ? ["-picturesPaused"] : [])
            app.launch()
            app.buttons["addButton"].tap()
            XCTAssertTrue(add.waitForExistence(timeout: 5))
            XCTAssertEqual(add.label, "Add Screenshots")
            if paused {
                sleep(1)
                XCTAssertTrue(app.descendants(matching: .any)["addLinkField"].isHittable, "it opens at its top")
                snapshot("screenshots-\(mode)-0-opens")
            }
            reveal(add)
            if paused {
                sleep(1)
                snapshot("screenshots-\(mode)-1-add")
            }
            add.tap()
            if paused {
                XCTAssertTrue(app.staticTexts["All added. Reading their words waits until your iPhone is charging."].waitForExistence(timeout: 30))
                XCTAssertFalse(app.buttons["nameThem"].exists, "no numbers until the words are read")
                // Older links without a name still offer it. The new pictures don't yet.
                XCTAssertFalse(app.buttons["Name It: Picture"].exists, "nor a name asked for")
                if mode == "light" { XCTAssertTrue(app.buttons.matching(NSPredicate(format: "value == 'Not read yet'")).firstMatch.exists) }
                sleep(1)
                XCTAssertTrue(app.buttons["closePictures"].exists, "it can be put away while it waits")
                snapshot("screenshots-\(mode)-2-paused")
                app.terminate()
            }
        }
        XCTAssertTrue(app.staticTexts["5 added. You can search the words in 1 of them. Name the other 4 to find them more easily."].waitForExistence(timeout: 60))
        sleep(1)
        snapshot("screenshots-\(mode)-3-receipt")
        app.buttons["nameThem"].tap()
        XCTAssertTrue(app.navigationBars["1 of 4"].waitForExistence(timeout: 5))
    }

    /// Reading screenshots can take long enough to look away, so what came of it waits to be seen.
    func testTheReceiptForScreenshotsStaysUntilClosed() {
        launch("-sampleLinks", "-samplePicture", "-features", "instagramImport=off")
        app.buttons["addButton"].tap()
        let add = app.buttons["addScreenshots"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let receipt = app.staticTexts["1 added. You can search its words."]
        XCTAssertTrue(receipt.waitForExistence(timeout: 60))
        XCTAssertFalse(receipt.waitForNonExistence(timeout: 12))
        app.buttons["closePictures"].tap()
        XCTAssertTrue(receipt.waitForNonExistence(timeout: 5))
    }

    /// With nothing left to ask, it goes once the person moves on, so it doesn't stay over the saves.
    func testTheReceiptWithNothingToAskLeavesWhenThePersonMovesOn() {
        for opens in [false, true] {
            launch("-sampleLinks", "-samplePicture", "-features", "instagramImport=off")
            addScreenshotsFromPlus()
            let receipt = app.staticTexts["1 added. You can search its words."]
            XCTAssertTrue(receipt.waitForExistence(timeout: 60))
            if opens {
                button(beginning: "Recipe: Miso").tap()
                XCTAssertTrue(app.navigationBars[Self.library].waitForNonExistence(timeout: 5))
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
            } else {
                app.swipeUp()
            }
            XCTAssertTrue(receipt.waitForNonExistence(timeout: 5), opens ? "opened something" : "scrolled")
            app.terminate()
        }
        // It still offers naming, so it waits.
        launch("-sampleLinks", "-samplePhotos", "-features", "instagramImport=off")
        addScreenshotsFromPlus()
        XCTAssertTrue(app.buttons["nameThem"].waitForExistence(timeout: 60))
        app.swipeUp()
        sleep(2)
        XCTAssertTrue(app.buttons["nameThem"].exists)
    }

    private func addScreenshotsFromPlus() {
        app.buttons["addButton"].tap()
        let add = app.buttons["addScreenshots"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
    }

    func testTheEmptyPageAddsManyScreenshots() { photographEmptyAdd("light") }
    func testDesignEmptyPageDark() { photographEmptyAdd("dark", "-forceDarkMode") }
    func testDesignEmptyPageLargestText() { photographEmptyAdd("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// The picker opens from the empty page itself.
    private func photographEmptyAdd(_ mode: String, _ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-samplePhotos", "-features", "instagramImport=off"] + arguments
        app.launch()
        let add = app.buttons["emptyAddScreenshots"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for _ in 0..<5 where !add.isHittable { app.swipeUp() }
        sleep(1)
        snapshot("empty-\(mode)")
        add.tap()
        XCTAssertTrue(app.buttons["nameThem"].waitForExistence(timeout: 60))
    }

    func testTheNameBoxShowsWholeWithTheLargestText() {
        let size = ["-features", "instagramImport=off", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        func assertWholeBox(_ name: String) {
            let field = app.textFields["nameField"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            sleep(1)
            snapshot(name)
            // The box reaches a little past the words in it.
            XCTAssertLessThanOrEqual(field.frame.maxY + 12, app.buttons["nextToName"].frame.minY, name)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "identifier == 'factsToName' AND label BEGINSWITH 'Saved'")).firstMatch.exists, name)
        }
        app.launchArguments = ["-uiTesting", "-sampleLinks", "-samplePhotos"] + size
        app.launch()
        app.buttons["addButton"].tap()
        let picture = app.buttons["choosePicture"]
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        picture.tap()
        XCTAssertTrue(app.buttons["nameThem"].waitForExistence(timeout: 60))
        app.buttons["nameThem"].tap()
        assertWholeBox("name-largest-picture")
        app.terminate()
        // A link, with collections to choose among.
        app.launchArguments = ["-uiTesting", "-sampleLinks", "-filedLinks"] + size
        app.launch()
        let tab = button(beginning: "No name yet")
        reveal(tab)
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        few.tap()
        assertWholeBox("name-largest-link")
    }

    /// Closed in the middle: the next time, it says how many to choose again.
    func testDesignPicturesLeftBehind() {
        for (mode, arguments) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            let left = "<dict><key>00000000-0000-0000-0000-000000000000</key><integer>212</integer></dict>"
            app.launchArguments = ["-uiTesting", "-sampleLinks", "-unfinishedPictures", left] + arguments
            app.launch()
            XCTAssertTrue(app.alerts["212 Pictures Weren’t Added"].waitForExistence(timeout: 10))
            sleep(1)
            snapshot("screenshots-\(mode)-4-left-behind")
            app.terminate()
        }
    }

    /// The picture is kept with the save, so it's in sight until then, also when there's a link.
    func testTheChosenPictureStaysInSightBesideALink() {
        for (mode, typed, arguments) in [("light", false, [String]()), ("light-typed", true, []), ("dark", false, ["-forceDarkMode"]), ("largest", true, Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-sampleLinks", "-samplePicture", "-features", "instagramImport=off"] + arguments
            app.launch()
            app.buttons["addButton"].tap()
            let field = app.textFields["addLinkField"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            if typed { field.typeText("https://example.com/typed") }
            app.buttons["choosePicture"].tap()
            // Once its words are in, and among them a link.
            let linked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "Miso"), object: field)
            XCTAssertEqual(XCTWaiter().wait(for: [linked], timeout: 60), .completed)
            XCTAssertTrue((field.value as? String ?? "").contains("example.com"))
            XCTAssertTrue(app.images["Your picture"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.alerts.firstMatch.exists)
            for _ in 0..<5 where app.images["Your picture"].frame.minY > app.frame.height * 0.4 { app.swipeUp() }
            sleep(1)
            snapshot("screenshots-\(mode)-5-beside-a-link")
            let choose = app.buttons["choosePicture"], several = app.buttons["addScreenshots"]
            XCTAssertLessThanOrEqual(app.images["Your picture"].frame.maxY, choose.frame.minY, "the picture is above both rows, \(mode)")
            XCTAssertEqual(several.frame.minY, choose.frame.maxY, accuracy: 1, "rows as close as elsewhere, \(mode)")
            app.terminate()
        }
    }

    func testDesignSeveralPicturesLight() { photographSeveralPictures("light") }
    func testDesignSeveralPicturesDark() { photographSeveralPictures("dark", "-forceDarkMode") }
    func testDesignSeveralPicturesLargestText() { photographSeveralPictures("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    private func photographSeveralPictures(_ mode: String, _ arguments: String...) {
        let start = ["-uiTesting", "-sampleLinks", "-samplePhotos", "-features", "instagramImport=off"] + arguments
        app.launchArguments = start
        app.launch()
        app.buttons["addButton"].tap()
        let picture = app.buttons["choosePicture"]
        XCTAssertTrue(picture.waitForExistence(timeout: 5))
        picture.tap()
        let name = app.buttons["nameThem"]
        XCTAssertTrue(name.waitForExistence(timeout: 30))
        sleep(1)
        snapshot("many-\(mode)-1-home")
        name.tap()
        XCTAssertTrue(app.textFields["nameField"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("many-\(mode)-2-name-picture")
        // Home behind the sheet has a card of that name, which can't be tapped there.
        let headings = app.staticTexts.matching(identifier: "Picture").allElementsBoundByIndex
        XCTAssertFalse(headings.contains { $0.isHittable }, "the picture says more than its placeholder name")
        app.navigationBars.buttons["Done"].tap()

        app.terminate()
        app.launch()
        let tab = button(beginning: "No name yet")
        reveal(tab)
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        few.tap()
        let play = app.buttons["showPost"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        sleep(1)
        snapshot("many-\(mode)-3-name-link")
        play.tap()
        XCTAssertTrue(app.buttons["hidePost"].waitForExistence(timeout: 5))
        sleep(2)
        snapshot("many-\(mode)-4-playing")

        app.terminate()
        app.launchArguments = ["-uiTesting", "-sampleCollections", "-samplePhotos"] + arguments
        app.launch()
        let looks = button(beginning: "Nail")
        reveal(looks)
        looks.tap()
        choose(app.buttons["From Your Photos"], from: app.buttons["addToCollection"])
        XCTAssertTrue(app.buttons["nameThem"].waitForExistence(timeout: 30))
        sleep(1)
        snapshot("many-\(mode)-5-collection")
    }

    func testNameAFewPlaysThePost() {
        openNaming()
        let play = app.buttons["showPost"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertEqual(play.label, "Watch")
        play.tap()
        let hide = app.buttons["hidePost"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["openToName"].exists, "the player has its own way out")
        hide.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        // The next one isn't already playing.
        play.tap()
        app.buttons["nextToName"].tap()
        XCTAssertTrue(app.navigationBars["2 of 8"].waitForExistence(timeout: 5))
        XCTAssertFalse(hide.exists)
    }

    func testAnotherCollectionKeepsWhatWasTyped() {
        openNaming("-filedLinks")
        app.textFields["nameField"].typeText("Zebra nails")
        let trips = app.buttons["Trips"]
        choose(trips, from: app.buttons["nameCollection"])
        XCTAssertTrue(app.navigationBars["1 of 1"].waitForExistence(timeout: 5))
        app.navigationBars["1 of 1"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["No name yet, 29"].waitForExistence(timeout: 5))
    }

    /// Saves in the first few that were never shown are still to be named when their collection is chosen.
    func testChoosingACollectionOffersTheOnesNotReachedYet() {
        openNaming("-filedLinks")
        // Two are skipped, one of them in Sofas. The third, in Sofas too, is on screen with no answer yet.
        for shown in ["2 of 8", "3 of 8"] {
            app.buttons["nextToName"].tap()
            XCTAssertTrue(app.navigationBars[shown].waitForExistence(timeout: 5))
        }
        choose(app.buttons["Sofas"], from: app.buttons["nameCollection"])
        XCTAssertTrue(app.navigationBars["1 of 1"].waitForExistence(timeout: 5))
    }

    /// With nothing left to do about them, the panel doesn't wait to be closed.
    func testThePanelAboutPicturesLeavesWhenNothingIsLeftToDo() {
        addTheSamePicturesAgain()
        let said = app.staticTexts["4 were already here"]
        XCTAssertTrue(said.waitForExistence(timeout: 20))
        XCTAssertTrue(said.waitForNonExistence(timeout: 15))
    }

    func testThePanelAboutPicturesStaysWithLargeText() {
        addTheSamePicturesAgain("-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        let said = app.staticTexts["4 were already here"]
        XCTAssertTrue(said.waitForExistence(timeout: 20))
        XCTAssertFalse(said.waitForNonExistence(timeout: 12))
    }

    /// While one still needs a name, it stays.
    func testThePanelAboutPicturesStaysWhileNamesAreMissing() {
        addSeveralPicturesFromPlus()
        XCTAssertTrue(app.buttons["nameThem"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["nameThem"].waitForNonExistence(timeout: 12))
    }

    private func addTheSamePicturesAgain(_ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-sampleLinks", "-samplePhotos", "-features", "instagramImport=off"] + arguments
        app.launch()
        for round in 0..<2 {
            app.buttons["addButton"].tap()
            let picture = app.buttons["choosePicture"]
            XCTAssertTrue(picture.waitForExistence(timeout: 5))
            picture.tap()
            if round == 0 {
                let close = app.buttons["closePictures"]
                XCTAssertTrue(close.waitForExistence(timeout: 30))
                close.tap()
            }
        }
    }

    /// The first of the saves without a name, with the field ready to type in.
    private func openNaming(_ more: String...) {
        app.launchArguments = ["-uiTesting", "-sampleLinks", "-features", "instagramImport=off"] + more
        app.launch()
        let tab = button(beginning: "No name yet")
        reveal(tab)
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        few.tap()
        let field = app.textFields["nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
    }

    /// A search that comes up empty says how many saves have no name, and offers to look through them.
    func testASearchThatMissesOffersTheSavesWithoutAName() {
        // As in a release, where bringing in Instagram's file is off.
        launch("-sampleLinks", "-features", "instagramImport=off")
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("chrome nails")
        let look = app.buttons["lookThrough"]
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["30 saves have no name yet"].exists)
        sleep(1)
        snapshot("121-search-offers")
        look.tap()
        let field = app.textFields["nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["1 of 8"].exists)
        field.tap()
        field.typeText("Chrome nails\n")
        app.navigationBars["2 of 8"].buttons["Done"].tap()
        // The same search, still typed, finds it at once. It's the only one with the words, so it's the first.
        XCTAssertTrue(button(beginning: "Idea: Chrome nails.").waitForExistence(timeout: 5))
        XCTAssertTrue(look.waitForNonExistence(timeout: 3), "the results are good now")
        sleep(1)
        snapshot("122-search-finds-it")
    }

    /// The keyboard leaves the field and "Save Name" in view, at every text size.
    func testTheKeyboardNeverCoversNaming() {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryXXXL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            app.launchArguments = ["-uiTesting", "-sampleLinks", "-features", "instagramImport=off", "-UIPreferredContentSizeCategoryName", size]
            app.launch()
            let tab = button(beginning: "No name yet")
            reveal(tab)
            tab.tap()
            let few = app.buttons["nameAFewUnnamed"]
            reveal(few)
            few.tap()
            let field = app.textFields["nameField"], save = app.buttons["nextToName"], keyboard = app.keyboards.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            revealInItem(field)
            field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
            field.typeText("Zebra nails")
            sleep(1)
            snapshot("126-naming-keyboard-\(size)")
            XCTAssertEqual(save.label, "Save Name")
            for element in [field, save] {
                XCTAssertTrue(element.isHittable, "\(size) \(element.frame)")
                XCTAssertLessThanOrEqual(element.frame.maxY, keyboard.frame.minY, "\(size) under the keyboard: \(element.frame)")
            }
            XCTAssertLessThanOrEqual(field.frame.maxY, save.frame.minY, "\(size) one over the other")
            if size.contains("Accessibility") { assertOnlyTheQuestionIsLeft(size) }
        }
    }

    /// The same with a picture above the field, which leaves it even less room.
    func testTheKeyboardNeverCoversNamingAPicture() {
        for size in ["UICTContentSizeCategoryXXXL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            app.launchArguments = ["-uiTesting", "-sampleCollections", "-UIPreferredContentSizeCategoryName", size]
            app.launch()
            let tab = button(beginning: "No name yet")
            reveal(tab)
            tab.tap()
            let few = app.buttons["nameAFewUnnamed"]
            reveal(few)
            few.tap()
            let field = app.textFields["nameField"], save = app.buttons["nextToName"], keyboard = app.keyboards.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            revealInItem(field)
            field.tap()
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
            // Typed in two goes, so the second shows the keyboard is still the field's.
            field.typeText("Red")
            sleep(1)
            field.typeText("woods")
            XCTAssertEqual(field.value as? String, "Redwoods", size)
            XCTAssertLessThanOrEqual(field.frame.maxY, save.frame.minY, "\(size) one over the other")
            sleep(1)
            snapshot("126-naming-picture-keyboard-\(size)")
            if size.contains("Accessibility") { assertOnlyTheQuestionIsLeft(size) }
        }
    }

    /// With the largest text, what is above the question leaves while typing, so the whole field is in view.
    private func assertOnlyTheQuestionIsLeft(_ size: String) {
        XCTAssertFalse(app.buttons["openToName"].exists, size)
        XCTAssertFalse(app.staticTexts["factsToName"].exists, size)
        // The heading over the field gives it its room. The field says it to VoiceOver, between the bar and the button.
        let field = app.textFields["nameField"], done = app.navigationBars.buttons["Done"]
        XCTAssertTrue(field.isHittable, "\(size) \(field.frame)")
        XCTAssertEqual(field.label, "What is it?", size)
        XCTAssertGreaterThanOrEqual(field.frame.minY, done.frame.maxY, "\(size) under the bar: \(field.frame)")
        XCTAssertLessThanOrEqual(field.frame.maxY, app.buttons["nextToName"].frame.minY, "\(size) under the button: \(field.frame)")
        XCTAssertTrue(app.frame.contains(field.frame), "\(size) \(field.frame)")
        XCTAssertTrue(app.keyboards.firstMatch.exists, size)
    }

    /// In a long library the new save is out of sight, so a line says it's there, and opens it.
    func testAddingSaysItWorked() {
        launch("-seedSampleData")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        app.buttons["addButton"].tap()
        let field = app.textFields["addLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        field.typeText("Zebra crossing poster")
        app.buttons["confirmAddButton"].tap()
        let open = app.buttons["openAdded"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saved'")).firstMatch.exists)
        sleep(1)
        snapshot("127-added")
        open.tap()
        XCTAssertTrue(app.buttons["Favorite"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Zebra'")).firstMatch.exists)
    }

    /// The same link again is the same save, and its line still gets its full time.
    func testAddingTheSameLinkAgainSaysSoForItsFullTime() throws {
        launch("-seedSampleData")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        /// Gives when Add was tapped.
        func addTheLink() -> Date {
            app.buttons["addButton"].tap()
            let field = app.textFields["addLinkField"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText("https://example.com/z")
            app.buttons["confirmAddButton"].tap()
            return .now
        }
        let first = addTheLink(), second = addTheLink()
        // Only a second one within the first line's time shows anything.
        try XCTSkipIf(second.timeIntervalSince(first) > 7.5, "this Mac was too slow to add it twice in time")
        // Past the first line's eight seconds, and within the second's.
        Thread.sleep(until: first.addingTimeInterval(9))
        XCTAssertTrue(app.buttons["openAdded"].exists)
    }

    /// Without an address to write to there's no row. With one, the page shows what the email will say.
    func testTellUs() {
        launch("-seedSampleData")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["How to Save"].waitForExistence(timeout: 5))
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertFalse(app.buttons["tellUsRow"].exists)

        launch("-seedSampleData", "-supportEmail", "help@example.com")
        app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons["tellUsRow"]
        XCTAssertTrue(app.staticTexts["How to Save"].waitForExistence(timeout: 5))
        revealInItem(row)
        row.tap()
        XCTAssertTrue(app.buttons["writeToUs"].waitForExistence(timeout: 5))
        for line in ["App version: ", "Build: ", "iOS: ", "Saves: ", "Saves with no name: ", "Collections: "] {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", line)).firstMatch.exists, line)
        }
    }

    /// With no mail app the button can't do its work, and what says so comes into view, however large the text.
    func testTellUsWithoutAMailAppSaysSoInView() {
        app.launchArguments = ["-uiTesting", "-seedSampleData", "-supportEmail", "help@example.com"] + Self.largestText
        app.launch()
        app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons["tellUsRow"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        for _ in 0..<15 where !row.exists || row.frame.maxY > app.frame.height * 0.85 { app.swipeUp() }
        row.tap()
        let write = app.buttons["writeToUs"]
        XCTAssertTrue(write.waitForExistence(timeout: 5))
        write.tap()
        let problem = app.descendants(matching: .any)["tellUsProblem"].firstMatch
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        sleep(2)
        snapshot("128-tell-us-no-mail")
        XCTAssertLessThan(problem.frame.minY, write.frame.minY, "\(problem.frame) under the button or further down")
        XCTAssertGreaterThan(problem.frame.maxY, 0, "\(problem.frame) scrolled past")
    }

    func testDesignWalkLight() { photographWalk("light") }
    func testDesignWalkDark() { photographWalk("dark", "-forceDarkMode") }
    func testDesignWalkLargestText() { photographWalk("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// The line after adding, naming with the keyboard up, and Tell Us.
    private func photographWalk(_ mode: String, _ arguments: String...) {
        func start(_ more: String...) {
            app.launchArguments = ["-uiTesting"] + more + arguments
            app.launch()
        }
        func shoot(_ name: String) {
            sleep(1)
            snapshot("walk-\(mode)-\(name)")
        }

        start("-seedSampleData")
        app.buttons["addButton"].tap()
        let link = app.textFields["addLinkField"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        link.typeText("Zebra crossing poster")
        app.buttons["confirmAddButton"].tap()
        XCTAssertTrue(app.buttons["openAdded"].waitForExistence(timeout: 5))
        shoot("1-added")

        start("-sampleLinks", "-features", "instagramImport=off")
        let tab = button(beginning: "No name yet")
        reveal(tab)
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        few.tap()
        let field = app.textFields["nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shoot("2-name-a-few")
        revealInItem(field)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        field.typeText("Zebra nails")
        shoot("3-name-a-few-typing")

        start("-seedSampleData", "-supportEmail", "help@example.com")
        app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons["tellUsRow"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        // With the largest text the row is many screens down.
        for _ in 0..<15 where !row.exists || row.frame.maxY > app.frame.height * 0.85 { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        shoot("4-settings")
        row.tap()
        XCTAssertTrue(app.buttons["writeToUs"].waitForExistence(timeout: 5))
        shoot("5-tell-us")
        app.swipeUp()
        shoot("6-tell-us-end")
    }

    func testASearchThatIsNotSureSaysSo() {
        launch("-seedSampleData")
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("orzo")
        let closest = app.staticTexts["Closest matches"]
        XCTAssertTrue(button(beginning: "Recipe: One-pan").waitForExistence(timeout: 5))
        XCTAssertFalse(closest.exists)
        search.typeText(" zebra")
        XCTAssertTrue(closest.waitForExistence(timeout: 5))
        XCTAssertTrue(button(beginning: "Recipe: One-pan").exists, "the results stay")
    }

    func testDesignSearchSureLight() { photographSureAndNot("light") }
    func testDesignSearchSureDark() { photographSureAndNot("dark", "-forceDarkMode") }
    func testDesignSearchSureLargestText() { photographSureAndNot("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    private func photographSureAndNot(_ mode: String, _ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-seedSampleData"] + arguments
        app.launch()
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("orzo")
        XCTAssertTrue(button(beginning: "Recipe: One-pan").waitForExistence(timeout: 5))
        sleep(1)
        snapshot("design-\(mode)-search-sure")
        search.typeText(" zebra")
        XCTAssertTrue(app.staticTexts["Closest matches"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("design-\(mode)-search-unsure")
    }

    /// Finding comes first: the newest saves start about a screen down, however many collections there are.
    func testTheFirstSaveStartsSoon() {
        let three = ["-seedSampleData", "-sampleCollections"]
        func size(_ name: String) -> [String] { ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + name] }
        let cases: [(name: String, arguments: [String], limit: CGFloat)] = [
            ("light", three, 1000), ("dark", three + ["-forceDarkMode"], 1000), ("none", ["-seedSampleData"], 720),
            ("large", three + size("AccessibilityL"), 1310), ("largest", three + size("AccessibilityXXXL"), 1920),
        ]
        var starts: [String: CGFloat] = [:]
        for (name, arguments, limit) in cases {
            app.launchArguments = ["-uiTesting"] + arguments
            app.launch()
            XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
            sleep(2)
            let tab = button(beginning: "All")
            XCTAssertTrue(tab.waitForExistence(timeout: 5))
            guard let first = firstSaveStart(below: tab) else { XCTFail("\(name): no save below the tabs"); continue }
            starts[name] = first
            print("First save starts at \(first) (\(name), limit \(limit))")
            XCTAssertLessThanOrEqual(first, limit, name)
        }
        XCTAssertEqual(starts["light"], starts["dark"])
    }

    /// Where the first card below the tabs starts, counted from the top of the page. It scrolls there, because the list
    /// doesn't make what's far below the screen.
    private func firstSaveStart(below tab: XCUIElement) -> CGFloat? {
        let atTop = tab.frame.minY
        let kinds = Self.kinds.map { NSPredicate(format: "label BEGINSWITH %@", $0 + ": ") }
        let cards = app.buttons.matching(NSCompoundPredicate(orPredicateWithSubpredicates: kinds))
        for _ in 0..<12 {
            let edge = tab.frame.maxY
            let below = cards.allElementsBoundByIndex.map(\.frame).filter { $0.minY >= edge }
            if let first = below.map(\.minY).min() { return first + atTop - tab.frame.minY }
            let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -250)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return nil
    }

    func testDesignHomeLight() { photographHome("light") }
    func testDesignHomeDark() { photographHome("dark", "-forceDarkMode") }
    func testDesignHomeLargeText() { photographHome("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL") }
    func testDesignHomeLargestText() { photographHome("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// Home from the top down, with no, three and ten collections.
    private func photographHome(_ mode: String, _ arguments: String...) {
        let libraries: [(name: String, arguments: [String])] = [
            ("0", ["-seedSampleData"]), ("3", ["-seedSampleData", "-sampleCollections"]),
            ("10", ["-seedSampleData", "-sampleCollections", "-collections", "10"]),
        ]
        for library in libraries {
            app.launchArguments = ["-uiTesting"] + library.arguments + arguments
            app.launch()
            XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
            // Long enough for the suggestion, which waits for Home to be left in peace.
            sleep(3)
            for page in 1...4 {
                snapshot("home-\(mode)-\(library.name)-\(page)")
                let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -550)), withVelocity: .slow, thenHoldForDuration: 0.3)
                sleep(1)
            }
        }
    }

    /// Home has to come to rest after coming back to it from a card, flinging to the top and going down again. Two lazy
    /// stacks, one above the other, kept measuring each other there and never stopped.
    func testHomeSettlesAfterComingBackFromACard() {
        app.launchArguments = ["-uiTesting", "-showcase", "-clock", "17:04"]
        app.launch()
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        for card in ["Recipe: One-pan", "Recipe: Miso butter", "Recipe: Recipe from Instagram", "Place: Café Quill"] {
            let start = Date()
            openCard(card)
            // A few swipes and a tap. One that never comes to rest takes a minute or more.
            XCTAssertLessThan(Date().timeIntervalSince(start), 30, "Home did not settle before \(card)")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
            for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        }
    }

    /// With a picture above it too, all of the field is above the button and what fades around it.
    func testAPictureLeavesRoomForItsName() {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryXXXL"] {
            app.launchArguments = ["-uiTesting", "-sampleCollections", "-UIPreferredContentSizeCategoryName", size]
            app.launch()
            let tab = button(beginning: "No name yet")
            reveal(tab)
            tab.tap()
            let few = app.buttons["nameAFewUnnamed"]
            reveal(few)
            few.tap()
            let field = app.textFields["nameField"], save = app.buttons["nextToName"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            revealInItem(field)
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
            field.typeText("Redwoods")
            sleep(1)
            snapshot("128-picture-naming-\(size)")
            XCTAssertLessThanOrEqual(field.frame.maxY + 28, save.frame.minY, "\(size): \(field.frame), \(save.frame)")
        }
    }

    func testDesignAgainLight() { photographAgain("light") }
    func testDesignAgainDark() { photographAgain("dark", "-forceDarkMode") }
    func testDesignAgainLargestText() { photographAgain("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// The states the walks above don't reach: an existing collection, everything left out, a picture without a name,
    /// the last page of naming, a very long name, and Tell Us without a mail app.
    private func photographAgain(_ mode: String, _ arguments: String...) {
        func start(_ more: String...) {
            app.launchArguments = ["-uiTesting"] + more + arguments
            app.launch()
        }
        func shoot(_ name: String) {
            sleep(1)
            snapshot("again-\(mode)-\(name)")
        }
        func scrollTo(_ element: XCUIElement) {
            for _ in 0..<15 where !element.exists || element.frame.maxY > app.frame.height * 0.85 { app.swipeUp(velocity: .slow) }
        }

        start("-sampleNails", "-sampleCollections")
        let row = scrollToSuggestion()
        scrollTo(row)
        XCTAssertTrue(row.label.contains("Add them?"), row.label)
        shoot("1-existing-row")
        row.tap()
        XCTAssertTrue(app.buttons["interestSave"].firstMatch.waitForExistence(timeout: 5))
        shoot("2-existing-saves")
        let yes = app.buttons["interestYes"]
        for _ in 0..<12 where !(yes.exists && !yes.isEnabled) {
            for save in app.buttons.matching(identifier: "interestSave").allElementsBoundByIndex where save.isHittable && save.isSelected && (!yes.exists || save.frame.maxY < yes.frame.minY) { save.tap() }
            // A swipe right after a tap is sometimes lost, or taken for something else.
            sleep(1)
            app.swipeUp(velocity: .slow)
        }
        XCTAssertFalse(yes.isEnabled)
        shoot("3-all-left-out")

        start("-sampleCollections")
        let tab = button(beginning: "No name yet")
        reveal(tab)
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        few.tap()
        let field = app.textFields["nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        shoot("4-picture")
        scrollTo(field)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        field.typeText("Redwoods")
        shoot("5-picture-typing")
        field.typeText("\n")
        XCTAssertTrue(app.staticTexts["1 has a name"].waitForExistence(timeout: 5))
        shoot("6-last-page")

        start("-seedSampleData")
        app.buttons["addButton"].tap()
        let link = app.textFields["addLinkField"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        link.typeText("The striped crossing poster from the little print shop behind the station, the second one from the left")
        app.buttons["confirmAddButton"].tap()
        XCTAssertTrue(app.buttons["openAdded"].waitForExistence(timeout: 5))
        shoot("7-long-name")

        start("-seedSampleData", "-supportEmail", "help@example.com")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let tell = app.buttons["tellUsRow"]
        scrollTo(tell)
        tell.tap()
        XCTAssertTrue(app.buttons["writeToUs"].waitForExistence(timeout: 5))
        app.buttons["writeToUs"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["tellUsProblem"].firstMatch.waitForExistence(timeout: 5))
        shoot("8-no-mail")
    }

    /// The library search is measured on (`-messyLibrary`): captions, screenshot text and what's in pictures are all found.
    func testTheMessyLibrary() {
        launch("-messyLibrary", "-features", "instagramImport=off")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 20))
        sleep(3)
        snapshot("123-messy-home")
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("wifi password at the cabin")
        XCTAssertTrue(button(beginning: "Idea: Welcome to Pine Hollow").waitForExistence(timeout: 20))
        sleep(1)
        snapshot("124-messy-caption-search")
        search.buttons["Clear text"].tap()
        // Only the pictures say it: none of these has words of its own.
        search.typeText("flower bouquet")
        XCTAssertTrue(button(beginning: "Idea: Picture").waitForExistence(timeout: 20))
        sleep(1)
        snapshot("125-messy-picture-search")
    }

    /// Nothing is made until it's asked and answered: the saves are shown first, one can be left out, and Undo takes it back.
    func testMakingTheSuggestedCollection() {
        launch("-sampleNails")
        let row = scrollToSuggestion()
        XCTAssertTrue(row.label.contains("9 saves could go in “Nails”"), row.label)
        row.tap()
        // The sheet's row, not the card of the same save behind it.
        let first = app.buttons.matching(identifier: "interestSave").matching(NSPredicate(format: "label BEGINSWITH %@", "Aura nails in soft pink")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isSelected, first.debugDescription)
        XCTAssertEqual(app.buttons["interestYes"].label, "Make Collection with 9")
        XCTAssertTrue(app.buttons["Cancel"].exists)
        first.tap()
        XCTAssertFalse(first.isSelected)
        XCTAssertEqual(app.buttons["interestYes"].label, "Make Collection with 8")
        let place = row.frame.minY
        app.buttons["interestYes"].tap()
        XCTAssertTrue(app.staticTexts["Made “Nails” with 8 saves"].waitForExistence(timeout: 5))
        // The row says so where the question was, though a collection came above it: Home stays where it is.
        let made = app.buttons["interestMade"]
        XCTAssertTrue(made.waitForExistence(timeout: 5))
        XCTAssertTrue(made.label.contains("Made “Nails”"), made.label)
        XCTAssertEqual(made.frame.minY, place, accuracy: 40)
        XCTAssertFalse(row.exists)
        app.buttons["undoDelete"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.frame.minY, place, accuracy: 40)
        XCTAssertFalse(made.exists)
        XCTAssertTrue(row.label.contains("9 saves could go in “Nails”"), row.label)

        row.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        app.buttons["interestYes"].tap()
        // The one left out isn't asked about again, and eight are in the collection.
        XCTAssertTrue(app.buttons["undoDelete"].waitForNonExistence(timeout: 15))
        XCTAssertFalse(row.exists)
        XCTAssertTrue(button(beginning: "Nails").exists)
        made.tap()
        XCTAssertTrue(app.navigationBars["Nails"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        // Once Home is back at the top and left in peace, the row goes.
        XCTAssertTrue(made.waitForExistence(timeout: 5))
        for _ in 0..<8 where !app.buttons["Not Now"].isHittable { app.swipeDown() }
        sleep(4)
        for _ in 0..<4 { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(made.exists)
    }

    func testSayingNoToTheSuggestedCollection() {
        launch("-sampleNails")
        let row = scrollToSuggestion()
        row.tap()
        let no = app.buttons["interestNo"]
        XCTAssertTrue(no.waitForExistence(timeout: 5))
        no.tap()
        XCTAssertTrue(app.staticTexts["Won’t ask about Nails again"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["undoDelete"].waitForNonExistence(timeout: 15))
        XCTAssertFalse(row.waitForExistence(timeout: 3))
    }

    func testDesignSuggestionLight() { photographSuggestion("light") }
    func testDesignSuggestionDark() { photographSuggestion("dark", "-forceDarkMode") }
    func testDesignSuggestionLargeText() { photographSuggestion("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    private func photographSuggestion(_ mode: String, _ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-sampleNails"] + arguments
        app.launch()
        func shoot(_ name: String) {
            sleep(1)
            snapshot("interest-\(mode)-\(name)")
        }
        let row = scrollToSuggestion()
        for _ in 0..<6 where !row.isHittable || row.frame.maxY > app.frame.height * 0.8 { app.swipeUp(velocity: .slow) }
        shoot("1-row")
        row.tap()
        let save = app.buttons["interestSave"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        shoot("2-saves")
        let yes = app.buttons["interestYes"]
        for _ in 0..<12 where !yes.isHittable { app.swipeUp() }
        if arguments.contains("UICTContentSizeCategoryAccessibilityXXXL") { shoot("3-answers") }
        yes.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Made'")).firstMatch.waitForExistence(timeout: 5))
        shoot("4-made")
    }

    /// Its own page offers the name before the longer way of filling it in, in the same words as everywhere.
    func testNamingFromItsOwnPage() {
        launch("-sampleLinks")
        let card = button(beginning: "Idea: Reel")
        reveal(card)
        card.tap()
        let name = app.buttons["nameThis"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.label, "Name It")
        XCTAssertLessThan(name.frame.minY, app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Come back here'")).firstMatch.frame.minY)
        name.tap()
        XCTAssertTrue(app.alerts["Name It"].waitForExistence(timeout: 3))
    }

    func testDesignUnnamedLight() { photographUnnamed("light") }
    func testDesignUnnamedDark() { photographUnnamed("dark", "-forceDarkMode") }
    func testDesignUnnamedLargestText() { photographUnnamed("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// Every state a save without a name can be seen in.
    private func photographUnnamed(_ mode: String, _ arguments: String...) {
        func start(_ more: String...) {
            app.launchArguments = ["-uiTesting"] + more + arguments
            app.launch()
        }
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        func search(_ words: String) -> XCUIElement {
            app.buttons["searchButton"].tap()
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(words)
            let look = app.buttons["lookThrough"]
            XCTAssertTrue(look.waitForExistence(timeout: 5))
            return look
        }

        start("-sampleLinks")
        let tab = button(beginning: "No name yet")
        reveal(tab)
        tab.tap()
        let few = app.buttons["nameAFewUnnamed"]
        reveal(few)
        shoot("120-no-name-yet")
        let row = app.buttons["nameIt"].firstMatch
        revealInItem(row)
        row.tap()
        let isLargest = arguments.contains("UICTContentSizeCategoryAccessibilityXXXL")
        func leaveNaming(_ name: String) {
            XCTAssertTrue((isLargest ? app.textFields["nameField"] : app.alerts["Name It"]).waitForExistence(timeout: 3))
            shoot(name)
            (isLargest ? app.navigationBars["1 of 1"].buttons["Done"] : app.alerts.buttons["Cancel"]).tap()
        }
        leaveNaming("128-library-name-box")
        for _ in 0..<3 where !few.isHittable { app.swipeDown(velocity: .slow) }
        few.tap()
        XCTAssertTrue(app.textFields["nameField"].waitForExistence(timeout: 5))
        shoot("123-name-a-few")
        app.navigationBars["1 of 8"].buttons["Done"].tap()
        let card = button(beginning: "Idea: Reel")
        reveal(card)
        card.tap()
        let name = app.buttons["nameThis"]
        revealInItem(name)
        shoot("124-link-page")
        name.tap()
        leaveNaming("125-name-box")

        start("-sampleLinks")
        _ = search("chrome nails")
        shoot("121-search-offers")

        start("-showcase", "-sampleLinks")
        _ = search("miso zebra")
        shoot("126-search-weak")

        app.launchArguments = ["-uiTesting", "-previewShareSheet", "-onlyALink"] + arguments
        app.launch()
        XCTAssertTrue(app.textFields["whatIsIt"].waitForExistence(timeout: 5))
        shoot("127-share-asks")
    }

    func testDarkModeLibrary() {
        launch(seeded: true, dark: true)
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("20-library-dark")
        openCard("Recipe: One-pan")
        XCTAssertTrue(app.staticTexts["Ingredients"].waitForExistence(timeout: 3))
        snapshot("21-recipe-dark")
    }

    // MARK: The lock screen button

    private static let searchLink = URL(string: "shareme-search://open")!

    /// The link, to the app as it is. `app.open` would start it again.
    private func tapSearchButton() { XCUIDevice.shared.system.open(Self.searchLink) }

    private func assertSearching(_ words: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field", file: file, line: line)
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [focused], timeout: 10), .completed, "no keyboard", file: file, line: line)
        if !words.isEmpty { XCTAssertEqual(field.value as? String, words, file: file, line: line) }
    }

    func testTheSearchButtonOpensSearchWhenTheAppWasClosed() {
        app.launchArguments = ["-uiTesting", "-seedSampleData"]
        app.open(Self.searchLink)
        assertSearching()
    }

    func testTheSearchButtonOpensSearchFromAnotherPageAndASheet() {
        launch("-seedSampleData")
        app.buttons["addButton"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        tapSearchButton()
        assertSearching()
        // Already there: what was typed stays, and the keyboard comes back.
        app.searchFields.firstMatch.typeText("zz")
        app.swipeUp()
        tapSearchButton()
        assertSearching("zz")
    }

    func testTheSearchButtonOpensSearchFromAPage() {
        launch("-seedSampleData")
        button(beginning: "Recipe").tap()
        XCTAssertTrue(app.buttons["searchButton"].waitForNonExistence(timeout: 5), "still on Home")
        tapSearchButton()
        assertSearching()
    }

    func testTheSearchButtonLeavesASheetWithWordsInIt() {
        launch("-seedSampleData")
        app.buttons["addButton"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        app.typeText("Lemon bars")
        tapSearchButton()
        sleep(2)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        XCTAssertTrue(app.buttons["Cancel"].exists)
    }

    func testTheSearchButtonOnlyOpensTheAppDuringTheWelcome() {
        launch("-showOnboarding")
        tapSearchButton()
        sleep(2)
        XCTAssertFalse(app.searchFields.firstMatch.exists)
    }

    func testDesignLockScreenRow() {
        for (mode, arguments) in [("light", []), ("dark", ["-forceDarkMode"]), ("largest", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            app.launchArguments = ["-uiTesting", "-seedSampleData"] + arguments
            app.launch()
            app.buttons["Settings"].firstMatch.tap()
            let row = app.staticTexts["lockScreenRow"]
            for _ in 0..<15 where !row.exists || row.frame.maxY > app.frame.height * 0.9 { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(row.exists)
            XCTAssertEqual(row.label, "Touch and hold your lock screen and tap Customize, then Lock Screen. Tap the space under the time and choose Olmi.")
            sleep(1)
            snapshot("lock-screen-row-\(mode)")
            app.terminate()
        }
    }

    /// Settings explains sharing with the same page Home offers, not in words of its own.
    func testDesignHowToShareFromSettings() {
        for (mode, arguments) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-seedSampleData"] + arguments
            app.launch()
            app.buttons["Settings"].firstMatch.tap()
            let row = app.buttons["howToShareRow"]
            // With the largest text the row isn't built until it's scrolled to.
            for _ in 0..<15 where !row.exists || !row.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(row.exists, mode)
            sleep(1)
            snapshot("settings-how-to-\(mode)-1-row")
            row.tap()
            XCTAssertTrue(app.staticTexts["Save from Any App"].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("settings-how-to-\(mode)-2-page")
            app.terminate()
        }
    }

    // MARK: The Home Screen widget

    private static let collectionLink = URL(string: "shareme-search://collection")!

    private func openNails(_ extra: [String] = []) {
        app.launchArguments = ["-uiTesting", "-sampleCollections"] + extra
        app.launch()
        let nails = button(beginning: "Collection: Nails")
        reveal(nails)
        nails.tap()
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 5))
    }

    private func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }

    private func showOnHomeScreen() {
        choose(app.buttons["Show on Home Screen"], from: app.buttons["Collection Options"])
        XCTAssertTrue(app.alerts.buttons["Show"].waitForExistence(timeout: 5))
        app.alerts.buttons["Show"].tap()
    }

    func testTheWidgetOpensTheChosenCollectionAndNothingBeforeThat() {
        openNails()
        back()
        XCUIDevice.shared.system.open(Self.collectionLink)
        sleep(2)
        XCTAssertFalse(app.buttons["Collection Options"].exists, "nothing is chosen")
        button(beginning: "Collection: Nails").tap()
        showOnHomeScreen()
        open(app.buttons["Collection Options"], showing: app.buttons["Remove From Home Screen"])
        // Closes the menu.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Remove From Home Screen"].waitForNonExistence(timeout: 5))
        back()
        XCUIDevice.shared.system.open(Self.collectionLink)
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["collectionName"].label.localizedCaseInsensitiveContains("Nails"))
    }

    func testTheWidgetsLinkLeavesASheetWithWordsInIt() {
        openNails()
        showOnHomeScreen()
        back()
        app.buttons["addButton"].tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        app.typeText("Lemon bars")
        XCUIDevice.shared.system.open(Self.collectionLink)
        sleep(2)
        XCTAssertTrue(app.buttons["Cancel"].exists)
        XCTAssertFalse(app.buttons["Collection Options"].exists)
    }

    func testDesignShowOnHomeScreen() {
        for (mode, arguments) in [("light", []), ("dark", ["-forceDarkMode"]), ("largest", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            openNails(arguments)
            let item = app.buttons["Show on Home Screen"]
            open(app.buttons["Collection Options"], showing: app.buttons["Send as Text"])
            // At the largest text the menu is longer than the screen, and what's below isn't there until it's scrolled to.
            for _ in 0..<6 where !item.exists || !item.isHittable {
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)), withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(item.waitForExistence(timeout: 3))
            sleep(1)
            snapshot("widget-menu-\(mode)")
            item.tap()
            XCTAssertTrue(app.alerts.buttons["Show"].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("widget-line-\(mode)")
            app.terminate()
        }
    }

    // MARK: Onboarding and Pro

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-uiTesting"] + arguments
        app.launch()
    }

    private func button(beginning prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Opens a menu and waits for something in it. A busy Mac can lose the tap that opens it, so then it's tapped again.
    @discardableResult
    private func open(_ menu: XCUIElement, showing item: XCUIElement, by opening: (XCUIElement) -> Void = { $0.tap() },
                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(menu.waitForExistence(timeout: 5), file: file, line: line)
        for _ in 0..<3 {
            opening(menu)
            if item.waitForExistence(timeout: 3) { return item }
        }
        XCTFail("the menu never showed \(item)", file: file, line: line)
        return item
    }

    private func choose(_ item: XCUIElement, from menu: XCUIElement, file: StaticString = #filePath, line: UInt = #line,
                        by opening: (XCUIElement) -> Void = { $0.tap() }) {
        open(menu, showing: item, by: opening, file: file, line: line).tap()
    }

    /// The suggestion waits below the first saves, where the list makes nothing until it's near. It's worked out while
    /// Home is at the top and still, so this waits there first and then goes down to it. A slow machine may not have it
    /// yet by then, and it's never added under someone who has scrolled, so this goes back up to wait again.
    private func scrollToSuggestion(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.buttons["interestSuggestion"]
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5), file: file, line: line)
        for attempt in 1...3 {
            sleep(5)
            for _ in 0..<10 where !row.exists || row.frame.maxY > app.frame.height * 0.8 { app.swipeUp(velocity: .slow) }
            if row.exists || attempt == 3 { break }
            for _ in 0..<10 { app.swipeDown(velocity: .fast) }
        }
        XCTAssertTrue(row.exists, file: file, line: line)
        return row
    }

    /// Scrolls until something is on screen, clear of the search field and the navigation bar, and has stopped moving.
    /// A touch while the list is still moving, or under either bar, does nothing.
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5), file: file, line: line)
        for _ in 0..<5 where !element.exists || element.frame.midY > app.frame.height * 0.8 {
            app.swipeUp()
            sleep(1)
        }
        // One swipe can go past it, under the navigation bar.
        for _ in 0..<3 where element.frame.midY < 140 {
            app.swipeDown(velocity: .slow)
            sleep(1)
        }
        // Collections are one row that goes sideways.
        for _ in 0..<12 where element.exists && !(0...app.frame.width).contains(element.frame.midX) {
            let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width / 2, dy: element.frame.midY))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: element.frame.midX > app.frame.width ? -160 : 160, dy: 0)))
            sleep(1)
        }
        XCTAssertTrue(element.isHittable, "at \(element.frame)", file: file, line: line)
    }

    /// Opens a library card, scrolling to it first.
    private func openCard(_ prefix: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = button(beginning: prefix)
        reveal(card, file: file, line: line)
        card.tap()
        XCTAssertTrue(app.staticTexts["Note"].waitForExistence(timeout: 5), "\(prefix) did not open", file: file, line: line)
    }

    /// Goes from a recipe as written to twice as much.
    private func double(file: StaticString = #filePath, line: UInt = #line) {
        let more = app.buttons["servingsMore"]
        revealInItem(more, file: file, line: line)
        XCTAssertTrue(more.isEnabled, file: file, line: line)
        more.tap()
    }

    /// Adds text through the Add screen and waits until it's in the library.
    private func save(_ text: String, with button: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.buttons[button].waitForExistence(timeout: 5), file: file, line: line)
        app.buttons[button].tap()
        let field = app.textFields["addLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
        // The first keyboard on a new simulator takes a while.
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        field.typeText(text)
        // On a slow machine the field gets it a little after the keys were pressed.
        _ = XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "value == %@", text), evaluatedWith: field)], timeout: 15)
        XCTAssertEqual(field.value as? String, text, "the keyboard lost something", file: file, line: line)
        let add = app.buttons["confirmAddButton"]
        XCTAssertTrue(add.isEnabled, "nothing to add", file: file, line: line)
        add.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the Add screen stayed open", file: file, line: line)
    }

    /// Nothing is sold until someone asks, however much they save. The welcome offer, where it's on, follows the sales screen once.
    func testOnboardingThenPaywallOnlyWhenAskedThenOfferOnce() {
        launch("-showOnboarding", "-chose", "recipe", "-samplePrices", "-features", "welcomeOffer=on")
        let notNow = app.buttons["skipOnboarding"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 5))
        snapshot("40-onboarding-welcome")
        notNow.tap()

        let close = app.buttons["closePaywall"]
        XCTAssertTrue(app.staticTexts[Self.emptyTitle].waitForExistence(timeout: 5))
        XCTAssertFalse(close.waitForExistence(timeout: 4), "onboarding ends in the library")

        app.buttons["sampleButton"].tap()
        for text in ["Call the plumber", "Paint the hallway green", "Learn to juggle", "Fix the bike", "Plant some tulips"] { save(text, with: "addButton") }
        XCTAssertFalse(close.waitForExistence(timeout: 5), "it never comes up by itself")

        app.buttons["Settings"].tap()
        let row = app.buttons["proRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Extras for recipes: scaling and one grocery list"), row.label)
        sleep(1)
        snapshot("49-settings-free")
        row.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Extras for recipes"].exists)
        XCTAssertTrue(app.staticTexts["7 days free, then $29.99 per year, renews automatically until you cancel in Settings."].exists)
        XCTAssertTrue(app.buttons["Restore Purchases"].exists)
        sleep(1)
        snapshot("45-paywall")
        close.tap()

        let decline = app.buttons["declineOffer"]
        XCTAssertTrue(decline.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '33% less'")).firstMatch.exists)
        sleep(1)
        snapshot("46-welcome-offer")
        decline.tap()
        XCTAssertTrue(decline.waitForNonExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertFalse(decline.waitForExistence(timeout: 4), "it's offered once")
        app.buttons["Done"].tap()
        save("Write to grandma", with: "addButton")
        XCTAssertFalse(close.waitForExistence(timeout: 4))
    }

    /// Someone who saves nails gets a sample about nails, and nothing about cooking until there's a recipe.
    func testNothingIsAboutFoodForSomeoneWhoSavesNails() {
        launch("-showOnboarding", "-chose", "idea", "-clock", "17:04")
        XCTAssertTrue(app.buttons["skipOnboarding"].waitForExistence(timeout: 5))
        app.buttons["skipOnboarding"].tap()
        XCTAssertTrue(app.staticTexts[Self.emptyTitle].waitForExistence(timeout: 5))
        app.buttons["sampleButton"].tap()
        XCTAssertTrue(button(beginning: "Idea: Chrome French tips").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["searchButton"].exists)
        XCTAssertFalse(app.buttons["groceriesButton"].exists)
        XCTAssertFalse(app.staticTexts["picksHeadline"].exists)
        sleep(1)
        snapshot("04-first-idea")
        save("Ingredients: 2 eggs, 1 avocado, chili flakes. Toast the bread and smash the avocado on top.", with: "addButton")
        XCTAssertTrue(app.buttons["groceriesButton"].waitForExistence(timeout: 10), "a recipe brings the cart")
    }

    func testWelcomeOfferIsOffUnlessTurnedOn() {
        launch("-showPaywall", "-samplePrices")
        let close = app.buttons["closePaywall"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["declineOffer"].waitForExistence(timeout: 3))
    }

    func testBuyingProUnlocksIt() throws {
        let session = try SKTestSession(configurationFileNamed: "ShareMe")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        defer { session.clearTransactions() }

        launch("-showPaywall")
        let buy = app.buttons["purchaseButton"]
        XCTAssertTrue(buy.waitForExistence(timeout: 15), "prices should load from the StoreKit configuration")
        buy.tap()
        // The trial reminder asks for notification permission.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 10) { allow.tap() }
        XCTAssertTrue(app.staticTexts[Self.emptyTitle].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Manage Subscription"].waitForExistence(timeout: 5))
        snapshot("47-settings-pro")
    }

    func testFreePlanLimitsAndGroceries() {
        launch("-seedSampleData", "-samplePrices")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        openCard("Recipe: One-pan")
        double()
        XCTAssertTrue(app.staticTexts["Cook for any number"].waitForExistence(timeout: 3))
        app.buttons["closePaywall"].tap()
        XCTAssertTrue(button(beginning: "1 cup orzo").waitForExistence(timeout: 3), "a blocked change must not half-apply")
    }

    /// While Pro isn't for sale, everything in it is free, and nothing says there's such a thing.
    func testWithoutProTheRecipeExtrasAreFree() {
        launch("-seedSampleData", "-samplePrices", "-features", "pro=off")
        let close = app.buttons["closePaywall"], add = app.buttons["addToGroceries"]
        let pro = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", ".*\\bPro\\b.*")).firstMatch
        openCard("Recipe: One-pan")
        double()
        XCTAssertTrue(button(beginning: "2 cups orzo").waitForExistence(timeout: 3))
        revealInItem(add)
        add.tap()
        XCTAssertFalse(pro.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openCard("Recipe: Brown butter")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        revealInItem(add)
        add.tap()
        XCTAssertFalse(close.waitForExistence(timeout: 3), "a second recipe on the list is free too")
        XCTAssertFalse(pro.exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["groceriesButton"].tap()
        XCTAssertTrue(button(beginning: "Butter").waitForExistence(timeout: 3))
        XCTAssertTrue(button(beginning: "Butter").label.contains("1¼ cups"))
        app.buttons["Done"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["proRow"].exists)
        XCTAssertFalse(app.buttons["Restore Purchases"].exists)
        XCTAssertFalse(pro.exists)
    }

    func testProScalesAndCombinesGroceries() {
        launch("-seedSampleData", "-forcePro")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        openCard("Recipe: One-pan")
        double()
        XCTAssertTrue(button(beginning: "2 cups orzo").waitForExistence(timeout: 3))
        let servings = app.staticTexts["servings"]
        XCTAssertEqual(servings.label, "Serves 4", "servings scale too")
        app.buttons["servingsMore"].tap()
        XCTAssertTrue(button(beginning: "3 cups orzo").waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["servingsMore"].isEnabled, "three times is the most")
        for _ in 0..<3 { app.buttons["servingsLess"].tap() }
        XCTAssertTrue(button(beginning: "½ cup orzo").waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["servingsLess"].isEnabled, "half is the least")
        for _ in 0..<2 { app.buttons["servingsMore"].tap() }
        XCTAssertTrue(button(beginning: "2 cups orzo").waitForExistence(timeout: 3))
        snapshot("50-recipe-scaled")
        let add = app.buttons["addToGroceries"]
        revealInItem(add)
        add.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openCard("Recipe: Brown butter")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        revealInItem(add)
        add.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.buttons["groceriesButton"].tap()
        XCTAssertTrue(app.navigationBars["Groceries"].waitForExistence(timeout: 3))
        let butter = button(beginning: "Butter")
        XCTAssertTrue(butter.waitForExistence(timeout: 3))
        XCTAssertTrue(butter.label.contains("1¼ cups"), butter.label)
        snapshot("51-groceries")
        butter.tap()
        let bought = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'In the Cart'")).firstMatch
        for _ in 0..<5 where !bought.exists { app.swipeUp() }
        XCTAssertTrue(bought.exists)
        snapshot("52-groceries-checked")
    }

    func testCookedTakesABiteAndCanBeUndone() {
        launch("-seedSampleData")
        openCard("Recipe: One-pan")
        let done = app.descendants(matching: .any).matching(identifier: "done").firstMatch
        for _ in 0..<6 where !done.exists || done.frame.maxY > app.frame.height * 0.8 { app.swipeUp() }
        // Which of the two a switch reports depends on the version of iOS.
        XCTAssertTrue(["Off", "0"].contains(done.value as? String), "\(String(describing: done.value))")
        done.tap()
        let on = expectation(for: NSPredicate(format: "value IN {'On', '1'}"), evaluatedWith: done)
        wait(for: [on], timeout: 3)
        sleep(1)
        snapshot("56-cooked")
        XCTAssertEqual(app.buttons["cook"].label, "Cook Again")
        done.tap()
        let off = expectation(for: NSPredicate(format: "value IN {'Off', '0'}"), evaluatedWith: done)
        wait(for: [off], timeout: 3)
        XCTAssertEqual(app.buttons["cook"].label, "Start Cooking")
    }

    func testAmountsThatStayTheSameSaySo() {
        launch("-forcePro")
        save("Ingredients: 2 eggs, 1 or 2 chiles, 1 avocado. Toast the bread and smash the avocado on top.", with: "emptyAddButton")
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 10))
        openCard("Recipe:")
        let chiles = button(beginning: "1 or 2 chiles")
        XCTAssertTrue(chiles.waitForExistence(timeout: 5))
        XCTAssertEqual(chiles.label, "1 or 2 chiles", "nothing to say about the recipe as written")
        double()
        XCTAssertTrue(button(beginning: "4 eggs").waitForExistence(timeout: 3))
        XCTAssertEqual(chiles.label, "1 or 2 chiles. Amount for 1×")
        XCTAssertEqual(button(beginning: "4 eggs").label, "4 eggs")
        snapshot("55-amount-not-scaled")
    }

    func testDeleteCanBeUndone() {
        launch("-seedSampleData")
        let mug = button(beginning: "Shopping:")
        reveal(mug)
        choose(app.buttons["Delete"], from: mug) { $0.press(forDuration: 1.2) }
        let undo = app.buttons["undoDelete"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertFalse(mug.exists)
        let search = app.buttons["searchButton"]
        XCTAssertTrue(search.exists)
        let settled = expectation(for: NSPredicate { _, _ in undo.exists && !undo.frame.intersects(search.frame) }, evaluatedWith: undo)
        settled.expectationDescription = "banner must come to rest clear of the search button"
        wait(for: [settled], timeout: 4)
        snapshot("53-undo")
        undo.tap()
        XCTAssertTrue(mug.waitForExistence(timeout: 3))
    }

    func testFindAndSendLight() { walkFindAndSend("light") }
    func testFindAndSendDark() { walkFindAndSend("dark", "-forceDarkMode") }
    func testFindAndSendLargestText() { walkFindAndSend("largest", isSlow: true, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// A price limit in search, a collection sent as text, and an Undo that waits for someone who reads large text.
    private func walkFindAndSend(_ mode: String, isSlow: Bool = false, _ arguments: String...) {
        func start(_ library: String...) {
            app.launchArguments = ["-uiTesting"] + library + arguments
            app.launch()
        }
        start("-messyLibrary", "-features", "instagramImport=off")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 20))
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("shopping over 100")
        XCTAssertTrue(button(beginning: "Shopping:").waitForExistence(timeout: 20))
        sleep(1)
        snapshot("price-\(mode)")

        start("-seedSampleData", "-sampleCollections")
        let collection = button(beginning: "Collection: K-pop")
        reveal(collection)
        collection.tap()
        let send = app.buttons["Send as Text"]
        open(app.buttons["Collection Options"], showing: send)
        sleep(1)
        snapshot("send-menu-\(mode)")
        send.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
        sleep(2)
        snapshot("send-sheet-\(mode)")

        start("-seedSampleData")
        let mug = button(beginning: "Shopping:")
        reveal(mug)
        choose(app.buttons["Delete"], from: mug) { $0.press(forDuration: 1.2) }
        let undo = app.buttons["undoDelete"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        if isSlow {
            sleep(12)
            XCTAssertTrue(undo.exists, "it waits for the next action")
            snapshot("undo-after-12s-\(mode)")
            let close = app.buttons["closeUndo"]
            XCTAssertTrue(close.isHittable, "there's a way to put it away")
            XCTAssertEqual(close.label, "Close")
            close.tap()
            XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
            XCTAssertFalse(mug.exists, "closing keeps it deleted")
        } else {
            sleep(1)
            XCTAssertFalse(app.buttons["closeUndo"].exists, "one that goes by itself needs no button")
            snapshot("undo-\(mode)")
            XCTAssertTrue(undo.waitForNonExistence(timeout: 15))
        }
    }

    func testScreenshotIsReadIntoARecipe() {
        launch("-importSampleScreenshot")
        let recipe = button(beginning: "Recipe: Miso butter noodles")
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 30))
        reveal(recipe)
        recipe.tap()
        XCTAssertTrue(button(beginning: "2 tbsp white miso").waitForExistence(timeout: 5))
        snapshot("54-from-screenshot")
    }

    func testPaywallDark() {
        launch("-showPaywall", "-samplePrices", "-forceDarkMode")
        XCTAssertTrue(app.buttons["closePaywall"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("48-paywall-dark")
    }

    // MARK: Instagram and collections

    func testSendingFromInstagram() {
        launch("-sampleInstagram")
        XCTAssertTrue(app.buttons["emptyInstagramButton"].waitForExistence(timeout: 5))
        app.buttons["emptyInstagramButton"].tap()
        let connect = app.buttons["connectInstagram"]
        XCTAssertTrue(connect.waitForExistence(timeout: 3))
        sleep(1)
        snapshot("60-instagram-intro")
        connect.tap()
        let code = app.textFields["instagramCode"]
        XCTAssertTrue(code.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["checkInstagram"].isEnabled)
        snapshot("61-instagram-code")
        code.tap()
        code.typeText("k7qx m2pa\n")
        XCTAssertTrue(app.staticTexts["You’re connected"].waitForExistence(timeout: 5))
        snapshot("65-instagram-connected")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
        openCard("Idea: Cherry nails")
        // An idea's own words are its caption, one tap away.
        let caption = button(beginning: "Original Caption")
        revealInItem(caption)
        caption.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'two tiny cherries'")).firstMatch.waitForExistence(timeout: 3))
        snapshot("62-from-instagram")
        // Instagram gave no link to this one, and the page says so.
        let noLink = app.staticTexts["noLink"]
        revealInItem(noLink)
        XCTAssertTrue(noLink.label.contains("didn’t give us a link"))
        snapshot("66-from-instagram-no-link")
    }

    /// As tabs, without the pages and covers of "Collections for Anything".
    func testCollections() {
        launch("-seedSampleData", "-features", "interests=off")
        let place = button(beginning: "Place: Café Quill")
        reveal(place)
        choose(app.buttons["Collections"], from: place) { $0.press(forDuration: 1.2) }
        let field = app.textFields["newCollectionField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Brooklyn weekend\n")
        XCTAssertTrue(button(beginning: "Brooklyn weekend").waitForExistence(timeout: 3))
        snapshot("63-collection-picker")
        app.buttons["Done"].firstMatch.tap()

        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Brooklyn weekend'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        reveal(button(beginning: "All"))
        for _ in 0..<4 where chip.frame.midX > app.frame.width - 20 {
            button(beginning: "Favorites").swipeLeft()
            sleep(1)
        }
        chip.tap()
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 3))
        XCTAssertTrue(place.exists)
        XCTAssertFalse(button(beginning: "Recipe:").exists)
        sleep(1)
        snapshot("64-collection")
        choose(app.buttons["Delete Collection"], from: app.buttons["Collection Options"])
        XCTAssertTrue(chip.waitForNonExistence(timeout: 5))
        reveal(button(beginning: "Recipe:")) // deleting a collection keeps what was in it
    }

    func testStartingACollection() {
        launch("-samplePhotos")
        let start = app.buttons["startCollection"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        let name = app.textFields["collectionNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        XCTAssertFalse(app.buttons["startThisCollection"].isEnabled)
        name.typeText("Gel nails")
        snapshot("100-start-collection")
        app.buttons["startThisCollection"].tap()

        // Their words suggest pictures. One tap changes that, and another changes it back.
        let pictures = app.buttons["Pictures"], list = app.buttons["List"]
        XCTAssertTrue(pictures.waitForExistence(timeout: 5))
        XCTAssertTrue(pictures.isSelected)
        sleep(1)
        snapshot("101-new-collection")
        list.tap()
        XCTAssertTrue(list.isSelected)
        pictures.tap()

        app.buttons["addPictures"].tap()
        let save = app.buttons["saveDate"]
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        button(beginning: "Tomorrow").tap()
        // Choosing a day adds the time and the reminder, which moves the field down.
        sleep(1)
        let companion = app.textFields["companionField"]
        companion.tap()
        companion.typeText("Dani\n")
        sleep(1)
        snapshot("102-collection-date")
        save.tap()
        XCTAssertTrue(field("picturesAdded").waitForExistence(timeout: 5))
        XCTAssertEqual(field("picturesAdded").label, "4 added. Name them to find them more easily.")
        XCTAssertTrue(app.buttons["collectionDate"].label.contains("Dani"))
        sleep(1)
        snapshot("103-pictures-added")

        app.buttons["showFullScreen"].tap()
        let number = app.staticTexts["lookNumber"]
        XCTAssertTrue(number.waitForExistence(timeout: 5))
        XCTAssertEqual(number.label, "1 of 4")
        app.buttons["nextLook"].tap()
        XCTAssertTrue(app.staticTexts["2 of 4"].waitForExistence(timeout: 3))
        app.buttons["lookDone"].tap()
        XCTAssertTrue(app.buttons["lookDone"].isSelected)
        app.buttons["closeLooks"].tap()

        // From a collection, search starts with what's in it.
        let search = app.buttons["searchCollection"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        XCTAssertTrue(app.staticTexts["In Gel nails"].waitForExistence(timeout: 5))
        app.searchFields.firstMatch.typeText("zzz")
        XCTAssertTrue(app.staticTexts["In Gel nails"].waitForNonExistence(timeout: 5))
        snapshot("104-search-nothing")
    }

    func testNothingAboutSharingWhileItIsOff() {
        launch("-sampleCollections", "-openInvite")
        XCTAssertTrue(app.staticTexts["collectionDay"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["join"].exists)
        let nails = button(beginning: "Collection: Nails")
        reveal(nails)
        XCTAssertFalse(app.buttons["joinWithInvite"].exists)
        XCTAssertFalse(button(beginning: "Shared collection:").exists)
        nails.tap()
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 5))
        open(app.buttons["Collection Options"], showing: app.buttons["Delete Collection"])
        XCTAssertFalse(app.buttons["Share With Others"].exists)
    }

    func testInvitesInSettings() {
        launch("-sampleCollections", "-sampleSharing", "-features", "sharedCollections=on")
        app.buttons["Settings"].tap()
        let join = app.buttons["joinFromSettings"]
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        join.tap()
        XCTAssertTrue(field("inviteField").waitForExistence(timeout: 5))
        app.buttons["notNow"].tap()
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["joinFromSettings"].exists)
    }

    /// Without it, the app would open and do nothing.
    func testTappingAnInviteWhileSharingIsOff() {
        launch("-sampleCollections", "-tapInvite")
        let problem = app.staticTexts["joinProblem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.label.hasPrefix("Sharing is off right now"))
    }

    func testNoReportWithoutAnAddress() {
        launch("-sampleCollections", "-sampleSharing", "-openShared", "-features", "sharedCollections=on")
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
        choose(app.buttons["People"], from: app.buttons["Collection Options"])
        XCTAssertTrue(app.buttons["Remove Cara"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Report Cara"].exists)
    }

    func testStoppingBringsOnesOwnBack() {
        launch("-sampleCollections", "-sampleSharing", "-features", "sharedCollections=on")
        let nails = button(beginning: "Collection: Nails")
        reveal(nails)
        nails.tap()
        choose(app.buttons["Share With Others"], from: app.buttons["Collection Options"])
        let name = app.textFields["sharedNameField"]
        XCTAssertTrue(app.buttons["shareAndInvite"].waitForExistence(timeout: 5))
        revealInItem(name)
        name.tap()
        name.typeText("Ana\n")
        app.buttons["shareAndInvite"].tap()
        XCTAssertTrue(app.buttons["inviteDone"].waitForExistence(timeout: 5))
        app.buttons["inviteDone"].tap()
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
        // Stopping brings one's own back, as it was.
        choose(app.buttons["Stop Sharing"], from: app.buttons["Collection Options"])
        let stop = app.buttons.matching(identifier: "Stop Sharing").firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        reveal(button(beginning: "Collection: Nails"))
        XCTAssertFalse(button(beginning: "Shared collection: Nails,").exists)
    }

    func testSharingACollection() {
        launch("-sampleCollections", "-sampleSharing", "-features", "sharedCollections=on")
        let nails = button(beginning: "Collection: Nails")
        reveal(nails)
        nails.tap()
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 5))
        choose(app.buttons["Share With Others"], from: app.buttons["Collection Options"])
        let share = app.buttons["shareAndInvite"], name = app.textFields["sharedNameField"]
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        XCTAssertFalse(share.isEnabled, "nobody is asked to go without a name")
        XCTAssertTrue(name.isHittable, "what the button waits for is in sight")
        XCTAssertTrue(app.staticTexts["Only the people you invite can read it. We can’t."].exists)
        let done = app.switches["shareDone"].firstMatch
        revealInItem(done)
        XCTAssertEqual(done.value as? String, "0", "what's ticked off stays private until they say so")
        // The one that got its name from the words in a picture goes without them, until they say so.
        let first = app.buttons.matching(identifier: "offeredSave").firstMatch
        for _ in 0..<4 where !first.isHittable { app.swipeDown() }
        XCTAssertTrue(first.label.hasPrefix("A picture"), first.label)
        first.tap()
        let details = app.switches["shareDetails"].firstMatch
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertEqual(details.value as? String, "0")
        XCTAssertTrue(app.staticTexts["The picture stays with you."].exists)
        let words = app.staticTexts["Daisies on a sheer base. Ask for Mia, Friday at 3."]
        XCTAssertFalse(words.exists)
        details.switches.firstMatch.tap()
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        details.switches.firstMatch.tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 5))
        app.navigationBars["What They’ll See"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        revealInItem(name)
        name.tap()
        name.typeText("Ana\n")
        share.tap()
        XCTAssertTrue(app.staticTexts["inviteLasts"].waitForExistence(timeout: 5))
        XCTAssertTrue(field("inviteCard").label.contains("Ana invites you to"))
        // Once copied, the same one isn't offered for sending too.
        app.buttons["copyInvite"].tap()
        XCTAssertTrue(app.buttons["anotherInvite"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sendInvite"].exists)
        app.buttons["inviteDone"].tap()

        // It opens, and Home has it once.
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Tried it, you"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        reveal(app.buttons["Shared collection: Nails"])
        XCTAssertFalse(button(beginning: "Collection: Nails").exists)
    }

    func testJoiningAndLeaving() {
        launch("-showOnboarding", "-openInvite", "-features", "sharedCollections=on")
        let name = app.textFields["sharedNameField"], join = app.buttons["join"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertFalse(join.isEnabled)
        revealInItem(name)
        name.tap()
        name.typeText("Ben\n")
        join.tap()
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["sharedPeople"].label.contains("With Cara"))

        choose(app.buttons["Save a Copy"], from: app.buttons["Collection Options"])
        XCTAssertTrue(field("copySaved").waitForExistence(timeout: 5))
        choose(app.buttons["Leave"], from: app.buttons["Collection Options"])
        let keep = app.buttons["Save a Copy and Leave"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        XCTAssertTrue(app.alerts.buttons["Cancel"].exists)
        keep.tap()
        // One copy, however often it's saved.
        let copy = button(beginning: "Place: The café with the blue tiles")
        reveal(copy)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place: The café'")).count, 1)
        XCTAssertFalse(button(beginning: "Shared collection:").exists)
    }

    /// Everything at the top of Home about a collection whose day is near, until "Not Now".
    func testCollectionLeadsHomeWhenItsDayIsNear() {
        launch("-seedSampleData", "-sampleCollections")
        XCTAssertTrue(app.staticTexts["collectionDay"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["collectionDay"].label.hasPrefix("Tomorrow"))
        app.buttons["openLeadingCollection"].tap()
        XCTAssertTrue(app.staticTexts["1 of 10"].waitForExistence(timeout: 5))
        app.buttons["closeLooks"].tap()

        XCTAssertTrue(app.buttons["searchCollection"].waitForExistence(timeout: 5))
        app.buttons["searchCollection"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.typeText("cherries")
        XCTAssertTrue(button(beginning: "Idea: Cherries").waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Everywhere else"].exists)
        snapshot("105-search-collection")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "orzo")
        XCTAssertTrue(app.staticTexts["Everywhere else"].waitForExistence(timeout: 5))
        snapshot("106-search-elsewhere")

        launch("-seedSampleData", "-sampleCollections")
        XCTAssertTrue(app.staticTexts["collectionDay"].waitForExistence(timeout: 5))
        app.buttons["Not Now"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["collectionDay"].waitForNonExistence(timeout: 5))
        let nails = button(beginning: "Collection: Nails")
        for _ in 0..<3 where !nails.exists { app.swipeUp() }
        XCTAssertTrue(nails.exists, "only its place at the top is given up")
    }

    /// Off until it's turned on. At noon, an appointment tomorrow has its reminder tonight.
    func testCollectionReminder() {
        launch("-seedSampleData", "-sampleCollections", "-clock", "12:00")
        let card = button(beginning: "Collection: Nails")
        reveal(card)
        card.tap()
        let date = app.buttons["collectionDate"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.tap()
        let remind = app.switches["remindMe"]
        XCTAssertTrue(remind.waitForExistence(timeout: 5))
        XCTAssertEqual(remind.value as? String, "0")
        XCTAssertTrue(remind.label.contains("Today"), remind.label)
        XCTAssertTrue(text(containing: "There’s no alert").exists)
        sleep(1)
        // Its words don't switch it, only the switch at the end does.
        remind.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let last = text(containing: "you get one alert")
        XCTAssertTrue(last.waitForExistence(timeout: 3))
        XCTAssertLessThan(last.frame.maxY, app.frame.maxY - 40, "the last line has room below it")
        snapshot("107-collection-reminder")
        app.buttons["saveDate"].tap()
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.tap()
        XCTAssertTrue(remind.waitForExistence(timeout: 5))
        XCTAssertEqual(remind.value as? String, "1")
        button(beginning: "No date").tap()
        XCTAssertTrue(remind.waitForNonExistence(timeout: 3))
    }

    func testCollectionReminderInTheDark() { photographReminder("dark", "-forceDarkMode") }
    func testCollectionReminderWithLargeText() { photographReminder("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL") }

    /// The last line can be read in full, also when it takes some scrolling to get there.
    private func photographReminder(_ mode: String, _ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-seedSampleData", "-sampleCollections", "-clock", "12:00"] + arguments
        app.launch()
        let card = button(beginning: "Collection: Nails"), date = app.buttons["collectionDate"]
        reveal(card)
        card.tap()
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        date.tap()
        let last = text(containing: "There’s no alert")
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        sleep(1)
        for _ in 0..<5 where last.frame.maxY > app.frame.maxY - 40 {
            app.swipeUp()
            sleep(1)
        }
        XCTAssertLessThan(last.frame.maxY, app.frame.maxY - 40)
        snapshot("114-collection-date-\(mode)")
    }

    private func text(containing words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    func testReminderOpensItsCollection() {
        launch("-seedSampleData", "-sampleCollections", "-tapReminder")
        XCTAssertTrue(app.buttons["searchCollection"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["searchCollection"].label, "Search Highway 1")
    }

    /// A new collection's page says that something saved before fits its name, and shows none of it until asked.
    func testANewCollectionOffersWhatWasAlreadySaved() {
        photographOffer("light")
    }

    func testDesignOfferedSavesDark() { photographOffer("dark", "-forceDarkMode") }

    func testDesignOfferedSavesLargestText() {
        photographOffer("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
    }

    /// `reveal` is for Home.
    private func scrollPage(to element: XCUIElement) {
        for _ in 0..<4 where !element.isHittable {
            app.swipeUp()
            sleep(1)
        }
    }

    private func startNailIdeas(_ arguments: [String] = []) {
        app.launchArguments = ["-uiTesting", "-seedSampleData"] + arguments
        app.launch()
        let start = app.buttons["startCollection"]
        reveal(start)
        start.tap()
        let name = app.textFields["collectionNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        name.typeText("Nail ideas")
        app.buttons["startThisCollection"].tap()
    }

    private func photographOffer(_ look: String, _ arguments: String...) {
        startNailIdeas(arguments)
        let row = app.buttons["offeredSaves"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertEqual(row.label, "You also saved some that fit")
        XCTAssertFalse(app.buttons["addChosenSaves"].exists, "nothing opens by itself")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'french tips'")).firstMatch.exists)
        // Clear of the bar at the bottom, which is tall with large text.
        for _ in 0..<8 where !row.exists || row.frame.maxY > app.frame.height * 0.6 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        sleep(1)
        snapshot("109-offer-row-\(look)")
        row.tap()

        // Only one of the samples is about nails.
        XCTAssertTrue(app.staticTexts["You also saved this"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Not Now"].exists)
        let add = app.buttons["addChosenSaves"]
        XCTAssertFalse(add.isEnabled)
        let nails = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'french tips'")).firstMatch
        XCTAssertTrue(nails.exists)
        XCTAssertFalse(nails.isSelected)
        sleep(1)
        snapshot("109-also-saved-\(look)")
        nails.tap()
        XCTAssertEqual(add.label, "Add 1 Save")
        add.tap()
        let skip = app.buttons["skipDate"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        XCTAssertFalse(row.exists, "it was used")
    }

    /// The row stays until it's used or refused, also after leaving the page. The other ways into the picker say Cancel.
    func testNotNowPutsTheOfferAway() {
        startNailIdeas()
        let row = app.buttons["offeredSaves"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        back()
        let card = button(beginning: "Collection: Nail ideas")
        reveal(card)
        card.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollPage(to: row)
        row.tap()
        let notNow = app.buttons["Not Now"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 5))
        notNow.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let choose = app.buttons["chooseSaves"]
        scrollPage(to: choose)
        choose.tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5))
        XCTAssertFalse(notNow.exists)
        app.buttons["Cancel"].tap()
        back()
        reveal(card)
        card.tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertFalse(row.exists)
    }

    /// The lock screen button's link, and the widget's, can be sent at any time.
    func testTheLinksLeaveAPickerWithTicks() {
        startNailIdeas()
        let row = app.buttons["offeredSaves"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        scrollPage(to: row)
        row.tap()
        let nails = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'french tips'")).firstMatch
        XCTAssertTrue(nails.waitForExistence(timeout: 5))
        nails.tap()
        XCUIDevice.shared.system.open(URL(string: "shareme-search://open")!)
        sleep(2)
        XCTAssertTrue(nails.exists)
        XCTAssertTrue(nails.isSelected)
        XCTAssertEqual(app.buttons["addChosenSaves"].label, "Add 1 Save")
    }

    func testAddingWhatIsAlreadySaved() {
        launch("-seedSampleData")
        let start = app.buttons["startCollection"]
        reveal(start)
        start.tap()
        let name = app.textFields["collectionNameField"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 10)
        // Nothing saved fits this name, so they aren't offered by themselves.
        name.typeText("Rainy days")
        app.buttons["startThisCollection"].tap()
        let choose = app.buttons["chooseSaves"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.tap()

        let add = app.buttons["addChosenSaves"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertFalse(add.isEnabled)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("orzo")
        let orzo = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'orzo'")).firstMatch
        XCTAssertTrue(orzo.waitForExistence(timeout: 5))
        orzo.tap()
        XCTAssertTrue(orzo.isSelected)
        XCTAssertEqual(add.label, "Add 1 Save")
        sleep(1)
        snapshot("108-choose-saves")
        add.tap()

        // The first one is in, so it asks for a date, as it does after pictures.
        let skip = app.buttons["skipDate"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        XCTAssertTrue(orzo.waitForExistence(timeout: 5))
        XCTAssertFalse(choose.exists)
    }

    func testCollectionCanBeDeletedFromItsPage() {
        launch("-seedSampleData", "-sampleCollections")
        let card = button(beginning: "Collection: K-pop")
        reveal(card)
        card.tap()
        let yuna = button(beginning: "Yuna, want it")
        XCTAssertTrue(yuna.waitForExistence(timeout: 5))
        app.buttons["Have It: Yuna"].tap()
        XCTAssertTrue(button(beginning: "Yuna, Have").waitForExistence(timeout: 3))
        choose(app.buttons["Delete Collection"], from: app.buttons["Collection Options"])
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        app.buttons["undoDelete"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 5))
    }

    func testCardsOpenAndAreTickedApart() {
        launch("-seedSampleData", "-sampleCollections")
        let collection = button(beginning: "Collection: K-pop")
        reveal(collection)
        collection.tap()
        let yuna = button(beginning: "Yuna, want it")
        XCTAssertTrue(yuna.waitForExistence(timeout: 5))
        yuna.tap()
        XCTAssertTrue(app.buttons["More"].waitForExistence(timeout: 5), "a card opens")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(yuna.waitForExistence(timeout: 5), "and isn't ticked by it")

        // Everything at once, and back again.
        choose(button(beginning: "Mark All as"), from: app.buttons["Collection Options"])
        XCTAssertTrue(button(beginning: "Yuna, Have").waitForExistence(timeout: 3))
        app.buttons["undoDelete"].tap()
        XCTAssertTrue(yuna.waitForExistence(timeout: 3))
        XCTAssertTrue(button(beginning: "Haru, Have").exists, "the ones ticked before stay")
    }

    // MARK: Coming back to saves

    func testForgottenSavesComeBack() {
        launch("-seedSampleData")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        let catchUp = app.buttons["catchUp"]
        reveal(catchUp)
        XCTAssertEqual(catchUp.label, "Catch up on 4")
        catchUp.tap()

        let plan = app.buttons["catchUpPlan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 3))
        sleep(1)
        snapshot("70-catch-up")
        choose(button(beginning: "Tomorrow Evening"), from: plan)
        XCTAssertTrue(app.navigationBars["2 of 4"].waitForExistence(timeout: 3))
        app.buttons["catchUpLetGo"].tap()
        XCTAssertTrue(app.navigationBars["3 of 4"].waitForExistence(timeout: 3))
        app.buttons["Back"].tap()
        XCTAssertTrue(app.navigationBars["2 of 4"].waitForExistence(timeout: 3))
        app.buttons["catchUpLetGo"].tap()
        XCTAssertTrue(app.navigationBars["3 of 4"].waitForExistence(timeout: 3))
        app.buttons["catchUpKeep"].tap()
        XCTAssertTrue(app.navigationBars["4 of 4"].waitForExistence(timeout: 3))
        app.buttons["catchUpKeep"].tap()
        XCTAssertTrue(app.staticTexts["1 planned · 2 kept · 1 let go"].waitForExistence(timeout: 3))
        sleep(1)
        snapshot("71-caught-up")
        app.buttons["Done"].tap()

        let all = expectation(for: NSPredicate(format: "label BEGINSWITH 'All, 6'"), evaluatedWith: button(beginning: "All"))
        wait(for: [all], timeout: 5)
        XCTAssertFalse(catchUp.exists)
    }

    func testStoppingCatchUpAsksBeforeDeleting() {
        launch("-seedSampleData")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        let catchUp = app.buttons["catchUp"]
        reveal(catchUp)
        catchUp.tap()
        XCTAssertTrue(app.buttons["catchUpLetGo"].waitForExistence(timeout: 3))
        app.buttons["catchUpLetGo"].tap()
        XCTAssertTrue(app.navigationBars["2 of 4"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Delete 1 Save"].waitForExistence(timeout: 3))
        app.buttons["Leave It for Later"].tap()
        XCTAssertTrue(catchUp.waitForExistence(timeout: 5))
        XCTAssertEqual(catchUp.label, "Catch up on 4", "nothing was deleted")
    }

    func testHomeIsNotAboutDinnerUnlessTheyChoseRecipes() {
        launch("-showcase", "-clock", "17:04")
        let headline = app.staticTexts["picksHeadline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "Today’s picks")
        XCTAssertTrue(button(beginning: "Open ").exists)
        for label in ["Make It Tonight", "Start Cooking"] { XCTAssertFalse(app.buttons[label].exists, label) }
        XCTAssertFalse(button(beginning: "Good for tonight").exists)
        sleep(1)
        snapshot("109-home-nothing-chosen")
    }

    func testDinnerLastsTheEvening() {
        launch("-seedSampleData", "-chose", "recipe", "-clock", "20:45")
        let headline = app.staticTexts["picksHeadline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "Dinner tonight")
        let pick = button(beginning: "Good for tonight: One-pan")
        pick.tap()
        XCTAssertTrue(app.staticTexts["Ingredients"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Looking at it doesn't lose it.
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "Dinner tonight")
        sleep(1)
        snapshot("75-dinner-question")
        app.buttons["makeItTonight"].firstMatch.tap()

        let dinner = button(beginning: "Tonight’s dinner: One-pan")
        XCTAssertTrue(dinner.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "Tonight")
        XCTAssertFalse(app.buttons["makeItTonight"].exists)
        let noAlert = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'There’s no alert to come'")).firstMatch
        XCTAssertTrue(noAlert.exists)
        sleep(1)
        snapshot("76-dinner-planned")
        openCard("Tonight’s dinner: One-pan")
        XCTAssertTrue(app.buttons["planItem"].label.hasPrefix("Planned for"))
        XCTAssertTrue(noAlert.waitForExistence(timeout: 3))
    }

    // MARK: Daily Pick

    func testDailyPickIsOfferedOnceAfterFirstUse() {
        launch("-seedSampleData", "-chose", "recipe", "-askDailyPick", "-clock", "17:04")
        let question = app.staticTexts["dailyPickQuestion"], tonight = app.buttons["makeItTonight"].firstMatch
        XCTAssertTrue(tonight.waitForExistence(timeout: 5))
        XCTAssertFalse(question.waitForExistence(timeout: 4), "never before anything was used")
        tonight.tap()
        XCTAssertTrue(question.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["dailyPickExample"].firstMatch.exists)
        app.buttons["declineDailyPick"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))

        openCard("Trip:")
        let plan = app.buttons["planItem"]
        revealInItem(plan)
        choose(button(beginning: "Tomorrow Evening"), from: plan)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        XCTAssertFalse(question.waitForExistence(timeout: 4), "asked once is enough")

        // It can still be turned on, and it's off until then.
        app.buttons["Settings"].tap()
        let daily = app.switches["Daily Pick"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
        XCTAssertEqual(daily.value as? String, "0")
        XCTAssertFalse(app.descendants(matching: .any)["dailyPickTime"].firstMatch.exists)
    }

    func testDailyPickCanBeHidden() {
        launch("-seedSampleData", "-chose", "recipe", "-askDailyPick", "-clock", "17:04", "-features", "dailyPick=off")
        let tonight = app.buttons["makeItTonight"].firstMatch
        XCTAssertTrue(tonight.waitForExistence(timeout: 5))
        tonight.tap()
        XCTAssertFalse(app.staticTexts["dailyPickQuestion"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["Weekly Reminder"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["Daily Pick"].exists)
    }

    func testDailyPickLight() { photographDailyPick("light") }
    func testDailyPickDark() { photographDailyPick("dark", "-forceDarkMode") }

    /// The question, then Settings once it's on.
    private func photographDailyPick(_ mode: String, _ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-showcase", "-chose", "recipe", "-askDailyPick", "-clock", "17:04"] + arguments
        app.launch()
        let tonight = app.buttons["makeItTonight"].firstMatch
        XCTAssertTrue(tonight.waitForExistence(timeout: 5))
        tonight.tap()
        let question = app.staticTexts["dailyPickQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 8))
        sleep(1)
        snapshot("design-\(mode)-43-daily-pick-question")
        app.buttons["turnOnDailyPick"].tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        app.buttons["Settings"].tap()
        let daily = app.switches["Daily Pick"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
        XCTAssertEqual(daily.value as? String, "1")
        XCTAssertTrue(app.descendants(matching: .any)["dailyPickTime"].firstMatch.exists)
        sleep(1)
        snapshot("design-\(mode)-44-daily-pick-settings")
    }

    func testPlanningAndPlaying() {
        launch("-seedSampleData")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        openCard("Trip:")
        XCTAssertTrue(app.staticTexts["More like this"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Route"].exists)
        let plan = app.buttons["planItem"]
        revealInItem(plan)
        choose(button(beginning: "Tomorrow Evening"), from: plan)
        let planned = expectation(for: NSPredicate(format: "label BEGINSWITH 'Planned for'"), evaluatedWith: plan)
        wait(for: [planned], timeout: 3)
        snapshot("72-planned")

        // Any other time, from the days side by side.
        choose(button(beginning: "Pick a Time"), from: plan)
        let day = app.buttons["planDay3"]
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        day.tap()
        XCTAssertTrue(day.isSelected)
        sleep(1)
        snapshot("77-pick-a-time")
        XCTAssertTrue(app.buttons["Another Day"].isHittable)
        XCTAssertTrue(app.buttons["confirmPlan"].isHittable, "the sheet is high enough for all of it")
        let weekday = String(day.label.prefix { $0 != "," })
        XCTAssertEqual(app.buttons["confirmPlan"].label, "Plan for \(weekday)")
        app.buttons["confirmPlan"].tap()
        let moved = expectation(for: NSPredicate(format: "label BEGINSWITH %@", "Planned for \(weekday)"), evaluatedWith: plan)
        wait(for: [moved], timeout: 5)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // A real public video. Whether it plays depends on the network, so only the app's part is checked.
        app.buttons["addButton"].tap()
        let field = app.textFields["addLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("https://www.youtube.com/watch?v=jNQXAC9IVRw")
        app.buttons["confirmAddButton"].tap()
        for _ in 0..<5 where !app.navigationBars[Self.library].isHittable { sleep(1) }
        // The title is the video's once it has been read, and the site's until then.
        let video = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'zoo' OR label CONTAINS[c] 'youtube'")).firstMatch
        // It's the first of the saves, which are below today's picks.
        for _ in 0..<4 { app.swipeDown() }
        reveal(video)
        sleep(8)
        snapshot("73-video-in-library")
        video.tap()
        let show = app.buttons["showPost"]
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        show.tap()
        XCTAssertTrue(app.buttons["hidePost"].waitForExistence(timeout: 5))
        sleep(6)
        snapshot("74-watching")
        app.buttons["hidePost"].tap()
        XCTAssertTrue(show.waitForExistence(timeout: 5))
    }

    // MARK: Sponsored suggestions

    func testSuggestionIsLabelledExplainedAndHideable() {
        launch("-seedSampleData", "-sampleSuggestions", "-features", "suggestions=on", "-samplePrices")
        openCard("Recipe: One-pan")
        let ad = app.buttons["Sponsored by Example Pasta Co.: Bronze-cut orzo from Puglia"]
        for _ in 0..<6 where !ad.exists || ad.frame.maxY > app.frame.height * 0.85 { app.swipeUp() }
        XCTAssertTrue(ad.exists)
        XCTAssertTrue(app.staticTexts["Sponsored · Example Pasta Co."].exists)
        sleep(1)
        snapshot("80-suggestion")

        let options = app.buttons["suggestionOptions"]
        choose(app.buttons["Why This Suggestion?"], from: options)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'mention orzo and parmesan'")).firstMatch.waitForExistence(timeout: 3))
        snapshot("81-why-this")
        app.buttons["OK"].tap()
        choose(app.buttons["Hide This"], from: options)
        XCTAssertTrue(ad.waitForNonExistence(timeout: 3))
    }

    func testProHasNoSuggestions() {
        launch("-seedSampleData", "-sampleSuggestions", "-features", "suggestions=on", "-forcePro")
        openCard("Recipe: One-pan")
        for _ in 0..<5 { app.swipeUp() }
        XCTAssertFalse(app.staticTexts["Sponsored · Example Pasta Co."].exists)
    }

    // MARK: Feature flags

    func testHiddenFeaturesLeaveNoTrace() {
        launch("-seedSampleData", "-samplePrices", "-features",
               "picks=off,planning=off,catchUp=off,weeklyReminder=off,dailyPick=off,playPosts=off,moreLikeThis=off,collections=off,groceries=off,pro=off")
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["picksHeadline"].exists)
        XCTAssertFalse(app.buttons["groceriesButton"].exists)
        openCard("Recipe: One-pan")
        for identifier in ["showPost", "planItem", "addToGroceries"] { XCTAssertFalse(app.buttons[identifier].exists, identifier) }
        // With nothing on sale, nothing is locked.
        double()
        XCTAssertTrue(button(beginning: "2 cups orzo").waitForExistence(timeout: 3))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["proRow"].exists)
    }

    /// As Release has it, with a save that an earlier version had planned.
    func testWithoutPicksCatchUpPlansAndGroceries() {
        for (mode, extra) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-seedSampleData", "-sampleCollections", "-samplePlanned",
                                   "-features", "picks=off,catchUp=off,planning=off,groceries=off"] + extra
            app.launch()
            XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("home-\(mode)")
            XCTAssertFalse(app.staticTexts["picksHeadline"].exists)
            XCTAssertFalse(app.buttons["groceriesButton"].exists)
            XCTAssertFalse(app.buttons["catchUp"].exists)
            XCTAssertTrue(app.buttons["searchButton"].isHittable)
            XCTAssertTrue(app.buttons["addButton"].isHittable)

            let nails = button(beginning: "Collection: Nails")
            reveal(nails)
            nails.tap()
            XCTAssertTrue(app.navigationBars["Nails"].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("collection-\(mode)")
            XCTAssertFalse(app.buttons["planItem"].exists)
            app.navigationBars.buttons.element(boundBy: 0).tap()

            openCard("Recipe: One-pan")
            sleep(1)
            snapshot("recipe-\(mode)")
            let plan = NSPredicate(format: "label CONTAINS[c] 'plan' OR label CONTAINS[c] 'grocer'")
            for _ in 0..<4 {
                XCTAssertFalse(app.buttons["planItem"].exists)
                XCTAssertFalse(app.buttons["addToGroceries"].exists)
                XCTAssertFalse(app.descendants(matching: .any).matching(plan).firstMatch.exists)
                app.swipeUp()
            }
        }
    }

    // MARK: Permission for AI

    private func addCaptionOnlyAICouldFollow() {
        save("The creamiest pasta recipe you will make all winter, you simmer it all in one pot and it is so good", with: "emptyAddButton")
    }

    func testNothingIsReadByAIWithoutPermission() {
        // Free: the question comes with the tap, and saying no leaves everything as it was.
        launch("-sampleDeepRead")
        addCaptionOnlyAICouldFollow()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'creamiest'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["aiQuestion"].exists, "nothing is automatic on the free plan")
        reveal(card)
        card.tap()
        let deepRead = app.buttons["deepRead"]
        XCTAssertTrue(deepRead.waitForExistence(timeout: 10))
        revealInItem(deepRead)
        deepRead.tap()
        let decline = app.buttons["declineAI"]
        XCTAssertTrue(decline.waitForExistence(timeout: 3))
        for word in ["Claude", "Anthropic", "text you pasted"] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.exists, word)
        }
        sleep(1)
        snapshot("95-ai-question")
        decline.tap()
        XCTAssertTrue(decline.waitForNonExistence(timeout: 3))
        let ingredient = button(beginning: "1 lb rigatoni")
        XCTAssertFalse(ingredient.exists)
        deepRead.tap()
        let allow = app.buttons["allowAI"]
        XCTAssertTrue(allow.waitForExistence(timeout: 3))
        allow.tap()
        XCTAssertTrue(ingredient.waitForExistence(timeout: 5))

        // Pro: the library asks before the first automatic read, and only once.
        launch("-sampleDeepRead", "-forcePro")
        addCaptionOnlyAICouldFollow()
        let question = app.buttons["aiQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        reveal(question)
        snapshot("96-ai-question-in-library")
        question.tap()
        XCTAssertTrue(decline.waitForExistence(timeout: 3))
        decline.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 5))
        app.buttons["Settings"].tap()
        let privacy = app.buttons["Reading & Privacy"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        for _ in 0..<4 where !privacy.exists || !privacy.isHittable { app.swipeUp() }
        privacy.tap()
        let toggle = app.switches["aiReading"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? String, "0")
        snapshot("97-ai-in-settings")
    }

    /// What happens to every save is said first: the link's site sees a visit, and Apple Maps is asked about places.
    func testThePrivacyPageSaysWhatASaveDoes() {
        for (mode, arguments) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-sampleDeepRead"] + arguments
            app.launch()
            app.buttons["Settings"].tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
            let privacy = app.buttons["Reading & Privacy"]
            for _ in 0..<8 where !privacy.exists || !privacy.isHittable { app.swipeUp() }
            privacy.tap()
            XCTAssertTrue(app.navigationBars["Reading & Privacy"].waitForExistence(timeout: 3))
            let says = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'so that site, and the one that keeps the picture, can see the visit' AND label CONTAINS 'is opened when you open that save' AND label CONTAINS 'looked up and drawn with Apple Maps'")).firstMatch
            XCTAssertTrue(says.waitForExistence(timeout: 3), mode)
            sleep(1)
            snapshot("97-privacy-\(mode)")
            for page in 2...(mode == "largest" ? 7 : 3) {
                app.swipeUp()
                sleep(1)
                snapshot("97-privacy-\(mode)-\(page)")
            }
        }
    }

    /// With the largest text the keyboard leaves little room, and the way to the saves without a name is still in it.
    func testTheLargestTextShowsTheWayBackAboveTheKeyboard() {
        app.launchArguments = ["-uiTesting", "-sampleLinks", "-features", "instagramImport=off"] + Self.largestText
        app.launch()
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("chrome nails")
        let look = app.buttons["lookThrough"], keyboard = app.keyboards.firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        sleep(1)
        snapshot("121-search-offers-largest")
        XCTAssertLessThanOrEqual(look.frame.maxY, keyboard.frame.minY, "under the keyboard: \(look.frame)")
        XCTAssertTrue(look.isHittable)
    }

    /// With the largest text a box for a name is squeezed, so the page for naming asks, about that one save.
    func testTheLargestTextNamesOnAPage() {
        for fromItsPage in [false, true] {
            app.launchArguments = ["-uiTesting", "-sampleLinks"] + Self.largestText
            app.launch()
            let tab = button(beginning: "No name yet")
            reveal(tab)
            tab.tap()
            if fromItsPage {
                let card = button(beginning: "Idea: Reel")
                reveal(card)
                card.tap()
                let name = app.buttons["nameThis"]
                revealInItem(name)
                name.tap()
            } else {
                let row = app.buttons["nameIt"].firstMatch
                revealInItem(row)
                row.tap()
            }
            let field = app.textFields["nameField"]
            XCTAssertTrue(field.waitForExistence(timeout: 5), "from its page: \(fromItsPage)")
            XCTAssertFalse(app.alerts.firstMatch.exists)
            XCTAssertTrue(app.navigationBars["1 of 1"].exists, "only that one")
            revealInItem(field)
            field.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
            field.typeText("Zebra nails")
            sleep(1)
            snapshot("128-naming-one-\(fromItsPage ? "from-page" : "from-card")")
            app.buttons["nextToName"].tap()
            // Back where they were, as from the box.
            XCTAssertTrue(field.waitForNonExistence(timeout: 5))
            if !fromItsPage { XCTAssertTrue(app.buttons["No name yet, 29"].waitForExistence(timeout: 5)) }
        }
    }

    /// The closest matches come first: the line about saves without a name waits until after four of them.
    func testWeakResultsComeBeforeTheSavesWithoutAName() {
        for (mode, arguments) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-messyLibrary"] + arguments
            app.launch()
            app.buttons["searchButton"].tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap()
            search.typeText("ramen zebra")
            XCTAssertTrue(app.staticTexts["Closest matches"].waitForExistence(timeout: 30))
            let look = app.buttons["lookThrough"]
            XCTAssertTrue(look.waitForExistence(timeout: 5))
            sleep(1)
            snapshot("124-weak-search-\(mode)")
            let cards = app.buttons.matching(NSPredicate(format: "label MATCHES '(Recipe|Place|Product|Trip|Idea): (.|\\n)*'"))
            let above = cards.allElementsBoundByIndex.filter { $0.frame.midY < look.frame.minY }
            // With the largest text the list builds only what's near the screen, so there it's enough that results lead.
            if mode == "largest" { XCTAssertFalse(above.isEmpty, mode) } else { XCTAssertEqual(above.count, 4, "\(mode): \(above.map(\.label))") }
            guard mode != "largest" else { continue }
            for _ in 0..<4 where !look.isHittable { app.swipeUp() }
            sleep(1)
            snapshot("124-weak-search-\(mode)-offer")
        }
    }

    /// The first screen promises what's true of every kind of save: it can be found again.
    func testTheWelcomePromisesFindingAgain() {
        for (mode, arguments) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            app.launchArguments = ["-uiTesting", "-showOnboarding", "-features", "instagramImport=off"] + arguments
            app.launch()
            let sentence = app.staticTexts["You saved it somewhere. Find it here."]
            XCTAssertTrue(sentence.waitForExistence(timeout: 5), mode)
            let line = app.staticTexts["Screenshots, links, posts and notes."]
            let add = app.buttons["onboardingAdd"], notNow = app.buttons["skipOnboarding"]
            sleep(1)
            for element in [sentence, line, notNow] { XCTAssertTrue(app.frame.contains(element.frame), "\(mode): \(element)") }
            XCTAssertLessThanOrEqual(sentence.frame.maxY, line.frame.minY, mode)
            XCTAssertLessThanOrEqual(line.frame.maxY, add.frame.minY, mode)
            XCTAssertLessThanOrEqual(add.frame.maxY, notNow.frame.minY, mode)
            snapshot("40-welcome-\(mode)")
            if mode == "largest" {
                app.swipeUp()
                sleep(1)
                snapshot("40-welcome-\(mode)-scrolled")
            }
            notNow.tap()
            let sample = app.buttons["sampleButton"]
            XCTAssertTrue(sample.waitForExistence(timeout: 5), mode)
            sleep(1)
            if mode != "largest" { XCTAssertTrue(sample.isHittable, "the sample is there without scrolling, \(mode)") }
            snapshot("41-not-now-\(mode)")
            app.terminate()
        }
    }

    /// Two states of the introduction that pass too quickly to be seen: the button while the first picture is on its
    /// way, and how far reading is.
    func testDesignWaitingInTheIntroduction() {
        for (mode, arguments) in [("light", [String]()), ("dark", ["-forceDarkMode"]), ("largest", Self.largestText)] {
            let start = ["-uiTesting", "-showOnboarding", "-samplePhotos", "-features", "instagramImport=off"] + arguments
            let add = app.buttons["onboardingAdd"]
            app.launchArguments = start + ["-stuckAdding"]
            app.launch()
            XCTAssertTrue(add.waitForExistence(timeout: 5))
            add.tap()
            XCTAssertTrue(app.buttons["Adding…"].waitForExistence(timeout: 5))
            sleep(1)
            snapshot("intro-\(mode)-1-adding")
            app.terminate()

            app.launchArguments = start + ["-manyPictures", "-stuckReading"]
            app.launch()
            XCTAssertTrue(add.waitForExistence(timeout: 5))
            add.tap()
            XCTAssertTrue(app.staticTexts["Reading 6 of 40. You can already search the first 5."].waitForExistence(timeout: 60))
            sleep(1)
            snapshot("intro-\(mode)-2-reading")
            app.terminate()
        }
    }

    func testFromTheWelcomeToFindingOne() { photographFirstFind("light") }
    func testDesignFirstFindDark() { photographFirstFind("dark", "-forceDarkMode") }
    func testDesignFirstFindLargestText() { photographFirstFind("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    /// Two taps after the pictures are chosen, then a word.
    private func photographFirstFind(_ mode: String, _ arguments: String...) {
        let start = ["-uiTesting", "-showOnboarding", "-samplePhotos", "-features", "instagramImport=off"] + arguments
        let add = app.buttons["onboardingAdd"], find = app.buttons["findOne"]
        app.launchArguments = start + ["-picturesPaused"]
        app.launch()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.staticTexts["All added. Reading their words waits until your iPhone is charging."].waitForExistence(timeout: 30))
        XCTAssertFalse(find.exists, "nothing is read yet")
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.staticTexts["What do you remember about it?"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("first-\(mode)-1-search-asks")
        app.typeText("parking")
        XCTAssertTrue(app.staticTexts["Nothing yet for “parking”"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["lookThrough"].exists, "they're waiting to be read")
        let waits = NSPredicate(format: "label CONTAINS %@", "Reading their words waits until your iPhone is charging.")
        XCTAssertTrue(app.staticTexts.matching(waits).firstMatch.exists, "search says why it's waiting")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'looks again by itself'")).firstMatch.exists)
        sleep(1)
        snapshot("first-\(mode)-2-nothing-yet")
        app.terminate()

        app.launchArguments = start
        app.launch()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.staticTexts["5 added. You can search the words in 1 of them."].waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["nameThem"].exists, "one thing at a time")
        sleep(1)
        snapshot("first-\(mode)-3-find-one")
        find.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        app.typeText("miso")
        XCTAssertTrue(button(beginning: "Recipe: Miso").waitForExistence(timeout: 10))
        sleep(1)
        snapshot("first-\(mode)-4-found")
        let back = app.navigationBars.buttons["BackButton"]
        // The first tap may only close the search field.
        if !back.exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["nameThem"].waitForExistence(timeout: 5), "naming comes after")
        sleep(1)
        snapshot("first-\(mode)-5-receipt")
        let share = app.buttons["howToShare"]
        share.tap()
        XCTAssertTrue(app.staticTexts["Save from Any App"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("first-\(mode)-6-how-to-share")
        app.buttons["Done"].tap()
        XCTAssertTrue(share.waitForNonExistence(timeout: 5), "shown once")
    }

    // MARK: Finishing a recipe

    private func field(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// Saves a caption that says it's a recipe but doesn't include one, and opens it.
    private func openRecipeWithNothingRead() {
        save("Creamy tuscan chicken dinner, full recipe in my video #recipe", with: "emptyAddButton")
        XCTAssertTrue(button(beginning: "Recipe:").waitForExistence(timeout: 10))
        openCard("Recipe:")
    }

    private func revealInItem(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<5 where !element.exists || element.frame.maxY > app.frame.height * 0.85 { app.swipeUp() }
        XCTAssertTrue(element.exists, file: file, line: line)
    }

    func testFinishingARecipe() {
        launch(seeded: false)
        openRecipeWithNothingRead()
        let paste = app.buttons["pasteRecipe"]
        revealInItem(paste)
        XCTAssertTrue(app.buttons["chooseRecipeScreenshot"].exists)
        snapshot("90-recipe-empty")
        // There's nothing to cook yet, so planning is out of the way, in the menu.
        XCTAssertFalse(app.buttons["planItem"].exists)
        open(app.buttons["More"].firstMatch, showing: app.buttons["Plan It"])
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.95)).tap()
        XCTAssertTrue(app.buttons["Plan It"].waitForNonExistence(timeout: 3))

        // Text that can't be split stays, with a reason.
        paste.tap()
        let pasted = field("pastedRecipe")
        XCTAssertTrue(pasted.waitForExistence(timeout: 5))
        pasted.tap()
        pasted.typeText("My favorite")
        app.buttons["splitRecipe"].tap()
        XCTAssertTrue(field("splitProblem").waitForExistence(timeout: 3))
        XCTAssertEqual(pasted.value as? String, "My favorite")
        snapshot("91-recipe-cannot-split")
        pasted.typeText("\nIngredients\n2 cups cream\nchicken thighs\nMethod\nSear the chicken.\nAdd the cream.")
        app.buttons["splitRecipe"].tap()

        // Split, and still open to correction.
        let ingredients = field("recipeIngredients")
        XCTAssertTrue(ingredients.waitForExistence(timeout: 5))
        XCTAssertEqual(ingredients.value as? String, "2 cups cream\nchicken thighs")
        sleep(1)
        snapshot("92-recipe-editor")
        app.buttons["saveRecipe"].tap()
        let chicken = button(beginning: "chicken thighs")
        XCTAssertTrue(chicken.waitForExistence(timeout: 5), "an ingredient needs no amount")

        // Reading the post again leaves it alone.
        choose(app.buttons["Read Again"], from: app.buttons["More"].firstMatch)
        sleep(3)
        XCTAssertTrue(chicken.exists)

        // Cancel asks first, and changes nothing.
        choose(app.buttons["Edit Recipe"], from: app.buttons["More"].firstMatch)
        XCTAssertTrue(ingredients.waitForExistence(timeout: 5))
        ingredients.tap()
        ingredients.typeText("zz")
        app.buttons["cancelRecipe"].tap()
        let discard = app.buttons["Discard Changes"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.tap()
        XCTAssertTrue(ingredients.waitForNonExistence(timeout: 5))
        XCTAssertTrue(button(beginning: "2 cups cream").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS 'zz'")).firstMatch.exists)
        snapshot("93-recipe-finished")
    }

    func testRecipeEditingCanBeHidden() {
        launch("-features", "editDetails=off")
        openRecipeWithNothingRead()
        XCTAssertTrue(app.staticTexts["Ingredients"].exists)
        for identifier in ["pasteRecipe", "chooseRecipeScreenshot", "typeRecipe"] { XCTAssertFalse(app.buttons[identifier].exists, identifier) }
        open(app.buttons["More"].firstMatch, showing: app.buttons["Read Again"])
        XCTAssertFalse(app.buttons["Edit Recipe"].exists)
    }

    // MARK: Large text

    func testLargeText() {
        launch("-seedSampleData", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("17-large-text")
        checkNothingIsUnderTheBar()
        // It's the last of the buttons, so the main one is in sight too.
        XCTAssertLessThanOrEqual(app.buttons["Not Now"].firstMatch.frame.maxY, app.buttons["searchButton"].frame.minY, "what to do now has to be in sight")
        openCard("Recipe: One-pan")
        snapshot("18-large-text-recipe")
        XCTAssertGreaterThanOrEqual(app.buttons["cook"].frame.height, 64)
        let plan = app.buttons["planItem"]
        for _ in 0..<12 where plan.frame.maxY > app.frame.height * 0.8 { app.swipeUp() }
        XCTAssertLessThan(plan.frame.minY, app.buttons["cook"].frame.minY, "a row on the page, not in the bar")
    }

    /// The hero's buttons start out above the search bar, or below the screen.
    private func checkNothingIsUnderTheBar(file: StaticString = #filePath, line: UInt = #line) {
        let bar = app.buttons["searchButton"].frame
        let buttons = app.buttons.matching(NSPredicate(format: "label IN %@", ["Make It Tonight", "Start Cooking", "Open Recipe", "Open Place", "Open Trip", "Open Idea", "Open It", "Not Now"])).allElementsBoundByIndex
        XCTAssertFalse(buttons.isEmpty, file: file, line: line)
        for button in buttons {
            XCTAssertTrue(button.frame.maxY <= bar.minY || button.frame.minY >= app.frame.maxY, "\(button.label) at \(button.frame), bar at \(bar)", file: file, line: line)
        }
    }

    // MARK: The design, for comparing with the mockups

    func testDesignLight() { photographDesign("light") }
    func testDesignDark() { photographDesign("dark", "-forceDarkMode") }

    private func photographDesign(_ mode: String, _ arguments: String...) {
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        func goBack() {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
            for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        }

        // Without pictures.
        app.launchArguments = ["-uiTesting", "-seedSampleData", "-clock", "17:04"] + arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        shoot("02-home-no-picture")
        for (card, name) in [("Shopping:", "12-product"), ("Trip:", "13-trip"), ("Idea:", "14-idea")] {
            openCard(card)
            shoot(name)
            goBack()
        }

        app.launchArguments = ["-uiTesting", "-showcase", "-clock", "17:04"] + arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("01-home")
        app.swipeUp()
        shoot("03-home-below")
        let all = button(beginning: "All")
        for _ in 0..<8 where all.frame.midY > 220 { app.swipeUp(velocity: .slow) }
        shoot("04-library")
        app.swipeUp()
        shoot("05-library-below")
        for _ in 0..<6 { app.swipeDown(velocity: .fast) }

        openCard("Recipe: One-pan")
        shoot("06-recipe")
        let start = app.buttons["cook"]
        start.tap()
        shoot("07-cooking")
        goBack()
        openCard("Recipe: Miso butter")
        shoot("08-recipe-no-picture")
        goBack()
        openCard("Recipe: Recipe from Instagram")
        XCTAssertTrue(app.buttons["pasteRecipe"].exists)
        shoot("09-link-only")
        goBack()
        openCard("Place: Café Quill")
        shoot("10-place")
        goBack()
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        shoot("15-search")

        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("16-large-text")
        checkNothingIsUnderTheBar()
        openCard("Recipe: One-pan")
        shoot("17-large-text-recipe")
    }

    func testDesignTwoLight() { photographPartTwo("light") }
    func testDesignTwoDark() { photographPartTwo("dark", "-forceDarkMode") }

    /// Share sheet, first run, sales screen, Catch Up, groceries, settings and Instagram.
    private func photographPartTwo(_ mode: String, _ arguments: String...) {
        func start(_ more: String...) {
            app.launchArguments = ["-uiTesting"] + more + arguments
            app.launch()
        }
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }

        start("-previewShareSheet", "-showcase")
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        shoot("20-share-sheet")

        start("-showOnboarding")
        XCTAssertTrue(app.buttons["onboardingAdd"].waitForExistence(timeout: 5))
        shoot("21-onboarding")
        app.buttons["skipOnboarding"].tap()
        XCTAssertTrue(app.buttons["emptyAddButton"].waitForExistence(timeout: 5))
        shoot("22-empty")

        start("-showPaywall", "-samplePrices")
        XCTAssertTrue(app.buttons["purchaseButton"].waitForExistence(timeout: 5))
        shoot("23-paywall")

        start("-showPaywall", "-samplePrices", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
        XCTAssertTrue(app.buttons["purchaseButton"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["purchaseButton"].isHittable)
        shoot("24-paywall-large-text")

        start("-sampleInstagram")
        XCTAssertTrue(app.buttons["emptyInstagramButton"].waitForExistence(timeout: 5))
        app.buttons["emptyInstagramButton"].tap()
        XCTAssertTrue(app.buttons["connectInstagram"].waitForExistence(timeout: 5))
        shoot("25-instagram")
        app.buttons["connectInstagram"].tap()
        XCTAssertTrue(app.textFields["instagramCode"].waitForExistence(timeout: 5))
        shoot("26-instagram-code")

        start("-showcase", "-forcePro", "-clock", "17:04")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        shoot("27-settings")
        app.buttons["Done"].tap()
        openCard("Recipe: One-pan")
        let add = app.buttons["addToGroceries"]
        revealInItem(add)
        add.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["groceriesButton"].waitForExistence(timeout: 5))
        app.buttons["groceriesButton"].tap()
        XCTAssertTrue(app.textFields["groceryField"].waitForExistence(timeout: 5))
        shoot("28-groceries")
        app.buttons["Done"].tap()
        let catchUp = app.buttons["catchUp"]
        if !catchUp.isHittable { for _ in 0..<5 { app.swipeDown(velocity: .fast) } }
        reveal(catchUp)
        catchUp.tap()
        XCTAssertTrue(app.buttons["catchUpKeep"].waitForExistence(timeout: 5))
        shoot("29-catch-up")
    }

    // MARK: Saves from Instagram's file

    private func openBringing(_ arguments: String...) {
        app.launchArguments = ["-uiTesting", "-showcase", "-sampleExport", "-features", "instagramImport=on"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        let row = app.buttons["bringSavesRow"]
        scroll(to: row)
        row.tap()
        XCTAssertTrue(app.buttons["askInstagram"].waitForExistence(timeout: 5))
    }

    /// In a sheet, where there's no library to go by.
    private func scroll(to element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<6 where !element.exists || !element.isHittable {
            app.swipeUp()
            sleep(1)
        }
        XCTAssertTrue(element.isHittable, file: file, line: line)
    }

    /// The sheets below the top one have a Done too.
    private func closeSheet() {
        app.buttons.matching(identifier: "Done").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        sleep(1)
    }

    func testBringingSavesNamingThemAndUndo() {
        openBringing()
        // Captions can go to be read once a save is opened, if the person allows it.
        let privacy = app.staticTexts["notInTheFile"].label
        XCTAssertTrue(privacy.contains("can be sent to our server"), privacy)
        XCTAssertFalse(privacy.contains("sent anywhere"), privacy)
        scroll(to: app.buttons["chooseExport"])
        app.buttons["chooseExport"].tap()
        let bring = app.buttons["bringSaves"]
        XCTAssertTrue(bring.waitForExistence(timeout: 5))
        XCTAssertEqual(bring.label, "Bring 30 Saves")
        XCTAssertTrue(text(containing: "You already have 1 of them").exists)
        let ramen = button(beginning: "Ramen places")
        scroll(to: ramen)
        ramen.tap()
        XCTAssertEqual(bring.label, "Bring 22 Saves")
        bring.tap()

        let name = app.buttons["nameAFew"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        XCTAssertTrue(text(containing: "1 was here already").exists)
        XCTAssertTrue(text(containing: "3 have no name yet. They wait at the end").exists)
        name.tap()
        let field = app.textFields["nameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["nextToName"].label, "Skip")
        field.tap()
        field.typeText("Zebra nails\n")
        XCTAssertTrue(app.navigationBars["2 of 3"].waitForExistence(timeout: 5))
        app.navigationBars["2 of 3"].buttons["Done"].tap()

        let undo = app.buttons["undoImport"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        scroll(to: undo)
        undo.tap()
        app.buttons["Take Out What It Added"].firstMatch.tap()
        XCTAssertTrue(app.buttons["askInstagram"].waitForExistence(timeout: 20))
        closeSheet()
        closeSheet()
        // The one that was named stays.
        let named = button(beginning: "Idea: Zebra nails")
        for _ in 0..<15 where !named.exists || !named.isHittable { app.swipeUp() }
        XCTAssertTrue(named.isHittable)
        XCTAssertFalse(app.buttons["homeNameAFew"].exists)
    }

    func testClosingWithDoneStartsOver() {
        openBringing()
        scroll(to: app.buttons["chooseExport"])
        app.buttons["chooseExport"].tap()
        XCTAssertTrue(app.buttons["bringSaves"].waitForExistence(timeout: 5))
        // A swipe doesn't close it: it wouldn't say what becomes of the file.
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(app.buttons["Back"].isHittable)
        closeSheet()
        app.buttons["bringSavesRow"].tap()
        XCTAssertTrue(app.buttons["askInstagram"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["bringSaves"].exists)
    }

    func testNoNamingIsOfferedWhenEverySaveHasAName() {
        openBringing()
        scroll(to: app.buttons["chooseExport"])
        app.buttons["chooseExport"].tap()
        XCTAssertTrue(app.buttons["bringSaves"].waitForExistence(timeout: 5))
        // The ones without a caption are in this collection, or in none.
        for row in ["Lisbon in May", "Not in a collection"] {
            let choice = button(beginning: row)
            scroll(to: choice)
            choice.tap()
        }
        app.buttons["bringSaves"].tap()
        XCTAssertTrue(app.buttons["undoImport"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["nameAFew"].exists)
        XCTAssertFalse(text(containing: "no name").exists)
        XCTAssertFalse(text(containing: "without a name").exists)
    }

    func testWhatCouldNotBeReadIsSaidOnThePage() {
        openBringing("-sampleUnread")
        scroll(to: app.buttons["chooseExport"])
        app.buttons["chooseExport"].tap()
        XCTAssertTrue(app.buttons["bringSaves"].waitForExistence(timeout: 5))
        let files = text(containing: "1 file couldn’t be read")
        scroll(to: files)
        XCTAssertTrue(files.exists)
        XCTAssertTrue(text(containing: "2 entries couldn’t be read in full").exists)
    }

    func testBringingSavesCanBeHidden() {
        launch("-features", "instagramImport=off")
        XCTAssertTrue(app.staticTexts[Self.emptyTitle].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["emptyBringSaves"].exists)
        app.buttons["emptyAddButton"].tap()
        XCTAssertTrue(app.textFields["addLinkField"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["addBringSaves"].exists)
    }

    func testDesignBringingLight() { photographBringing("light") }
    func testDesignBringingDark() { photographBringing("dark", "-forceDarkMode") }
    func testDesignBringingLargeText() { photographBringing("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL") }

    private func photographBringing(_ mode: String, _ arguments: String...) {
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        app.launchArguments = ["-uiTesting", "-showcase", "-sampleExport", "-sampleUnread", "-features", "instagramImport=on"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 5))
        app.buttons["Settings"].tap()
        scroll(to: app.buttons["bringSavesRow"])
        app.buttons["bringSavesRow"].tap()
        XCTAssertTrue(app.staticTexts["notInTheFile"].waitForExistence(timeout: 5))
        shoot("70-bring")
        scroll(to: app.staticTexts["notInTheFile"])
        app.swipeUp()
        shoot("70-bring-end")
        scroll(to: app.buttons["chooseExport"])
        app.buttons["chooseExport"].tap()
        XCTAssertTrue(app.buttons["bringSaves"].waitForExistence(timeout: 5))
        shoot("71-found")
        scroll(to: text(containing: "1 file couldn’t be read"))
        app.swipeUp()
        shoot("71-found-end")
        app.buttons["bringSaves"].tap()
        XCTAssertTrue(app.buttons["nameAFew"].waitForExistence(timeout: 20))
        shoot("72-brought")
        scroll(to: app.buttons["nameAFew"])
        app.buttons["nameAFew"].tap()
        XCTAssertTrue(app.navigationBars["1 of 3"].waitForExistence(timeout: 5))
        shoot("73-name-a-few")
        app.navigationBars["1 of 3"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["undoImport"].waitForExistence(timeout: 5))
        closeSheet()
        closeSheet()
        let later = app.buttons["homeNameAFew"]
        XCTAssertTrue(app.navigationBars[Self.library].waitForExistence(timeout: 5))
        // Those with a caption have a name, so they're all above it.
        for _ in 0..<60 where !later.exists || !later.isHittable { app.swipeUp() }
        XCTAssertTrue(later.isHittable)
        shoot("74-home-after")
    }

    func testDesignCollectionsLight() { photographCollections("light") }
    func testDesignCollectionsDark() { photographCollections("dark", "-forceDarkMode") }
    func testDesignCollectionsLargeText() {
        photographCollections("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
    }

    private func photographCollections(_ mode: String, _ arguments: String...) {
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        app.launchArguments = ["-uiTesting", "-sampleCollections", "-clock", "17:04"] + arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["collectionDay"].waitForExistence(timeout: 5))
        shoot("60-home-collection")
        reveal(button(beginning: "Collection: K-pop"))
        shoot("61-home-collections")
        for (name, picture) in [("Nails", "62-pictures"), ("K-pop", "63-have-want"), ("Highway 1", "64-map")] {
            let card = button(beginning: "Collection: \(name)")
            reveal(card)
            card.tap()
            XCTAssertTrue(app.buttons["searchCollection"].waitForExistence(timeout: 5))
            if name == "Highway 1" { sleep(2) } // the map draws itself
            shoot(picture)
            if name == "Nails" {
                app.buttons["showFullScreen"].tap()
                XCTAssertTrue(app.buttons["nextLook"].waitForExistence(timeout: 5))
                shoot("65-full-screen")
                app.buttons["closeLooks"].tap()
                XCTAssertTrue(app.buttons["collectionDate"].waitForExistence(timeout: 5))
            }
            if name == "Highway 1" {
                let missing = app.buttons["addPlace"]
                revealInItem(missing)
                shoot("66-map-below")
                missing.tap()
                XCTAssertTrue(app.textFields["placeField"].waitForExistence(timeout: 5))
                shoot("67-where-is-this-one")
                app.buttons["Cancel"].tap()
                choose(button(beginning: "Show As"), from: app.buttons["Collection Options"])
                choose(app.buttons["List"], from: button(beginning: "Show As"))
                shoot("68-list")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
        }
    }

    /// To show someone: the whole picture, under the buttons and the status bar, with the name below it and not on it.
    func testFullScreenShowsTheWholePicture() {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            launch("-sampleCollections", "-UIPreferredContentSizeCategoryName", size)
            let nails = button(beginning: "Collection: Nails")
            reveal(nails)
            nails.tap()
            let show = app.buttons["showFullScreen"]
            revealInItem(show)
            show.tap()
            let close = app.buttons["closeLooks"], next = app.buttons["nextLook"]
            let picture = app.images["lookPicture"].firstMatch, words = app.descendants(matching: .any)["lookWords"].firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout: 5))
            XCTAssertTrue(words.exists, size)
            sleep(1)
            snapshot("65-full-screen-\(size)")
            XCTAssertGreaterThanOrEqual(picture.frame.minY, close.frame.maxY, "\(size) under the top of the screen: \(picture.frame)")
            XCTAssertLessThanOrEqual(picture.frame.maxY, words.frame.minY + 1, "\(size) under the name: \(picture.frame) \(words.frame)")
            XCTAssertLessThanOrEqual(words.frame.maxY, next.frame.minY + 1, size)
            XCTAssertGreaterThan(picture.frame.height, app.frame.height * 0.25, "\(size) too small to show anyone")
        }
    }

    /// The button beside the main one, or with large text the menu.
    private func openInvite() {
        if app.buttons["invite"].waitForExistence(timeout: 3) { return app.buttons["invite"].tap() }
        app.buttons["Collection Options"].tap()
        app.buttons["Invite Someone"].tap()
    }

    func testDesignSharingLight() { photographSharing("light") }
    func testDesignSharingDark() { photographSharing("dark", "-forceDarkMode") }
    func testDesignSharingLargeText() {
        photographSharing("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
    }

    /// Starting to share, inviting, and what's in a shared collection.
    private func photographSharing(_ mode: String, _ arguments: String...) {
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        func goBack() { app.navigationBars.buttons.element(boundBy: 0).tap() }
        app.launchArguments = ["-uiTesting", "-sampleCollections", "-sampleSharing", "-clock", "17:04", "-supportEmail", "help@example.com", "-features", "sharedCollections=on"] + arguments
        app.launch()
        XCTAssertTrue(app.staticTexts["collectionDay"].waitForExistence(timeout: 5))
        let trip = button(beginning: "Shared collection: Highway 1")
        reveal(trip)
        shoot("70-home-shared")
        trip.tap()
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
        sleep(2) // the map draws itself
        shoot("71-shared-map")
        app.swipeUp()
        shoot("72-shared-map-below")
        let bridge = button(beginning: "3. Bixby Bridge")
        revealInItem(bridge)
        bridge.tap()
        XCTAssertTrue(app.switches["sharedDone"].waitForExistence(timeout: 5))
        shoot("73-shared-save")
        let report = app.buttons["Report…"]
        open(app.buttons["More"].firstMatch, showing: report)
        report.tap()
        XCTAssertTrue(app.buttons["writeReport"].waitForExistence(timeout: 5))
        shoot("106-report-save")
        app.buttons["Cancel"].tap()
        goBack()
        openInvite()
        XCTAssertTrue(app.staticTexts["inviteLasts"].waitForExistence(timeout: 5))
        shoot("74-invite")
        app.buttons["copyInvite"].tap()
        XCTAssertTrue(app.buttons["anotherInvite"].waitForExistence(timeout: 5))
        shoot("111-invite-copied")
        app.buttons["inviteDone"].tap()
        app.buttons["Collection Options"].tap()
        app.buttons["Report…"].tap()
        XCTAssertTrue(app.buttons["writeReport"].waitForExistence(timeout: 5))
        shoot("112-report-collection")
        app.buttons["Cancel"].tap()
        app.buttons["addToShared"].tap()
        XCTAssertTrue(app.buttons["addChosenSaves"].waitForExistence(timeout: 5))
        shoot("75-add-saves")
        // Nothing is added before they've seen what goes.
        for name in ["Cherries on nude", "Daisies"] {
            revealInItem(app.buttons[name])
            app.buttons[name].tap()
        }
        app.buttons["addChosenSaves"].tap()
        XCTAssertTrue(app.buttons["addToSharedNow"].waitForExistence(timeout: 5))
        shoot("107-look-before-adding")
        app.buttons["Cancel"].tap()
        choose(app.buttons["People"], from: app.buttons["Collection Options"])
        XCTAssertTrue(app.buttons["leaveShared"].waitForExistence(timeout: 5))
        shoot("76-people")
        app.buttons["Report Cara"].tap()
        XCTAssertTrue(app.buttons["writeReport"].waitForExistence(timeout: 5))
        shoot("103-report-person")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Remove Cara"].waitForExistence(timeout: 5))
        app.buttons["Remove Cara"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        shoot("77-remove-someone")
        app.alerts.buttons["Cancel"].tap()
        app.buttons["leaveShared"].tap()
        XCTAssertTrue(button(beginning: "Save a Copy and Stop").waitForExistence(timeout: 5))
        shoot("78-stop-sharing")

        // Someone else's, with their pictures still hidden, and then a list.
        for (name, picture) in [("Nails", "79-shared-pictures"), ("Dinners", "80-shared-list")] {
            app.terminate()
            app.launch()
            let card = button(beginning: "Shared collection: \(name)")
            reveal(card)
            card.tap()
            XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
            shoot(picture)
        }

        app.terminate()
        app.launch()
        let mine = button(beginning: "Collection: Nails")
        reveal(mine)
        mine.tap()
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 5))
        choose(app.buttons["Share With Others"], from: app.buttons["Collection Options"])
        XCTAssertTrue(app.buttons["shareAndInvite"].waitForExistence(timeout: 5))
        shoot("81-share")
        let all = app.buttons["seeAllOffered"]
        revealInItem(all)
        all.tap()
        XCTAssertTrue(app.navigationBars["What They’ll See"].waitForExistence(timeout: 5))
        shoot("108-all-offered")
        // The first is the one with words from a picture.
        let first = app.buttons.matching(identifier: "offeredSave").firstMatch, details = app.switches["shareDetails"].firstMatch
        XCTAssertTrue(first.label.hasPrefix("A picture") && first.label.contains("Only the name goes"), first.label)
        first.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        let words = app.staticTexts["Daisies on a sheer base. Ask for Mia, Friday at 3."]
        XCTAssertFalse(words.exists)
        shoot("109-one-offered")
        details.switches.firstMatch.tap()
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        shoot("110-one-offered-whole")
        // Back to the list, and then to the sheet.
        app.navigationBars["What They’ll See"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        sleep(1)
        app.navigationBars["What They’ll See"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["shareAndInvite"].waitForExistence(timeout: 5))
        app.swipeUp()
        shoot("82-share-below")

        // Ordinary saves of links, the main thing anyone shares, with one link to check.
        app.terminate()
        app.launchArguments.append("-sharedLinks")
        app.launch()
        let links = button(beginning: "Collection: Weekend")
        reveal(links)
        links.tap()
        XCTAssertTrue(app.buttons["Collection Options"].waitForExistence(timeout: 5))
        app.buttons["Collection Options"].tap()
        app.buttons["Share With Others"].tap()
        XCTAssertTrue(app.buttons["shareAndInvite"].waitForExistence(timeout: 5))
        shoot("113-share-links")
        // So few saves are all listed here, with the one to check first.
        // Found by what it says: with large text, one swipe may stop short of it or pass it.
        let check = app.buttons.matching(identifier: "offeredSave").matching(NSPredicate(format: "label CONTAINS 'Check the link'")).firstMatch
        revealInItem(check)
        shoot("114-share-links-saves")
        check.tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This page may be only for you, so only a name and the link go. Turn it on to see what else could."].exists)
        shoot("115-doubtful-offered")
        details.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Room 12, check in after 3."].waitForExistence(timeout: 5))
        shoot("116-doubtful-offered-whole")
        app.navigationBars["What They’ll See"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        XCTAssertTrue(check.label.contains("With your own words · Check the link"), check.label)
        shoot("117-links-offered-chosen")

        // The menu of someone else's collection, and the question before leaving it.
        app.terminate()
        app.launch()
        let theirs = button(beginning: "Shared collection: Nails")
        reveal(theirs)
        theirs.tap()
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
        app.buttons["Collection Options"].tap()
        XCTAssertTrue(app.buttons["Report…"].waitForExistence(timeout: 3))
        shoot("118-shared-menu")
        app.buttons["Leave"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        shoot("119-leave")
        app.alerts.buttons["Cancel"].tap()
    }

    func testDesignJoiningLight() { photographJoining("light") }
    func testDesignJoiningDark() { photographJoining("dark", "-forceDarkMode") }
    func testDesignJoiningLargeText() {
        photographJoining("large", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
    }

    /// Joining before anything else in the app has been seen, and every state a shared collection can be in.
    private func photographJoining(_ mode: String, _ arguments: String...) {
        func start(_ more: String...) {
            app.launchArguments = ["-uiTesting", "-features", "sharedCollections=on"] + more + arguments
            app.launch()
        }
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        start("-showOnboarding", "-openInvite")
        XCTAssertTrue(field("inviteCard").waitForExistence(timeout: 5))
        shoot("83-join")
        start("-showOnboarding", "-openInvite", "-usedInvite")
        XCTAssertTrue(app.staticTexts["joinProblem"].waitForExistence(timeout: 5))
        shoot("84-invite-used")
        XCTAssertTrue(app.buttons["Use Another Invite"].exists)
        XCTAssertFalse(app.buttons["Try Again"].exists, "a used invite never works")
        start()
        let join = app.buttons["joinWithInvite"]
        XCTAssertTrue(join.waitForExistence(timeout: 5))
        revealInItem(join)
        join.tap()
        XCTAssertTrue(field("inviteField").waitForExistence(timeout: 5))
        shoot("85-paste-invite")
        start("-sampleSharing", "-openShared", "-tooManyInvites")
        XCTAssertTrue(app.buttons["sharedPeople"].waitForExistence(timeout: 5))
        openInvite()
        XCTAssertTrue(app.staticTexts["inviteProblem"].waitForExistence(timeout: 5))
        shoot("86-too-many-invites")
        XCTAssertTrue(app.buttons["cancelInvites"].exists)
        XCTAssertFalse(app.buttons["Try Again"].exists)

        // Switched off again: still there to read, and to leave.
        app.launchArguments = ["-uiTesting", "-sampleSharing", "-openShared", "-supportEmail", "help@example.com"] + arguments
        app.launch()
        XCTAssertTrue(field("sharedNotice").waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["addToShared"].exists)
        XCTAssertFalse(app.buttons["invite"].exists)
        XCTAssertTrue(app.buttons["saveCopy"].exists)
        shoot("104-paused")
        open(app.buttons["Collection Options"], showing: app.buttons["Stop Sharing"])
        app.buttons["People"].tap()
        XCTAssertTrue(app.buttons["leaveShared"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Remove Cara"].exists)
        shoot("105-paused-people")

        let states = ["starting", "waiting", "stranger", "lateStranger", "newKeysLate", "offline", "unsent", "refused", "tooMany", "notFound", "stopped", "needsNew",
                      "ended", "removed", "withoutKeys", "needsUpdate"]
        for (index, state) in states.enumerated() {
            start("-sampleSharing", "-openShared", "-sharingState", state)
            let notice = field("sharedNotice")
            XCTAssertTrue(notice.waitForExistence(timeout: 5), state)
            revealInItem(notice)
            shoot("\(87 + index)-state-\(state)")
            guard ["stranger", "lateStranger"].contains(state) else { continue }
            choose(app.buttons["People"], from: app.buttons["Collection Options"])
            XCTAssertTrue(app.buttons["leaveShared"].waitForExistence(timeout: 5))
            // Whoever just joined gets a day to say who they are.
            XCTAssertEqual(app.buttons["Remove someone new"].exists, state == "lateStranger")
            shoot("\(87 + index)-state-\(state)-people")
        }
    }

    func testDesignThreeLight() { photographPartThree("light") }
    func testDesignThreeDark() { photographPartThree("dark", "-forceDarkMode") }

    /// Saves without pictures, what's done, planned and caught up on, and filling in a recipe.
    private func photographPartThree(_ mode: String, _ arguments: String...) {
        func start(_ more: String...) {
            app.launchArguments = ["-uiTesting"] + more + arguments
            app.launch()
        }
        func shoot(_ name: String) {
            sleep(1)
            snapshot("design-\(mode)-\(name)")
        }
        func goBack() {
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
            for _ in 0..<5 { app.swipeDown(velocity: .fast) }
        }
        func revealDone() -> XCUIElement {
            let done = app.descendants(matching: .any).matching(identifier: "done").firstMatch
            for _ in 0..<6 where !done.exists || done.frame.maxY > app.frame.height * 0.8 { app.swipeUp() }
            return done
        }

        start("-seedSampleData", "-clock", "17:04")
        reveal(button(beginning: "All"))
        button(beginning: "Places").tap()
        shoot("30-places-no-picture")
        openCard("Place: Café Quill")
        shoot("31-place-no-picture")

        start("-seedSampleData", "-clock", "17:04")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        openCard("Trip:")
        choose(button(beginning: "Tomorrow Evening"), from: app.buttons["planItem"])
        _ = revealDone()
        shoot("32-trip-planned")
        choose(button(beginning: "Pick a Time"), from: app.buttons["planItem"])
        XCTAssertTrue(app.buttons["confirmPlan"].waitForExistence(timeout: 3))
        shoot("33-pick-a-time")
        app.buttons["Cancel"].tap()
        goBack()
        openCard("Recipe: One-pan")
        revealDone().tap()
        shoot("34-cooked")

        start("-seedSampleData")
        let catchUp = app.buttons["catchUp"]
        reveal(catchUp)
        catchUp.tap()
        XCTAssertTrue(app.buttons["catchUpLetGo"].waitForExistence(timeout: 5))
        shoot("35-catch-up-no-picture")
        app.buttons["catchUpLetGo"].tap()
        for page in 2...4 {
            XCTAssertTrue(app.navigationBars["\(page) of 4"].waitForExistence(timeout: 3))
            app.buttons["catchUpKeep"].tap()
        }
        XCTAssertTrue(app.staticTexts["3 kept · 1 let go"].waitForExistence(timeout: 3))
        shoot("36-caught-up")

        start()
        XCTAssertTrue(app.buttons["emptyAddButton"].waitForExistence(timeout: 5))
        app.buttons["emptyAddButton"].tap()
        XCTAssertTrue(app.textFields["addLinkField"].waitForExistence(timeout: 5))
        shoot("37-add-link")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.textFields["addLinkField"].waitForNonExistence(timeout: 5))
        openRecipeWithNothingRead()
        let paste = app.buttons["pasteRecipe"]
        revealInItem(paste)
        shoot("38-recipe-empty")
        paste.tap()
        let pasted = field("pastedRecipe")
        XCTAssertTrue(pasted.waitForExistence(timeout: 5))
        pasted.tap()
        pasted.typeText("My favorite")
        app.buttons["splitRecipe"].tap()
        XCTAssertTrue(field("splitProblem").waitForExistence(timeout: 3))
        shoot("39-cannot-split")
        pasted.typeText("\nIngredients\n2 cups cream\nchicken thighs\nMethod\nSear the chicken.\nAdd the cream.")
        app.buttons["splitRecipe"].tap()
        XCTAssertTrue(field("recipeIngredients").waitForExistence(timeout: 5))
        shoot("40-recipe-editor")

        start("-seedSampleData", "-clock", "17:04", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        shoot("41-large-text-no-picture")
        openCard("Recipe: One-pan")
        shoot("42-large-text-recipe")
    }
}

/// A search that misses can be kept, and "Found It" later makes its words find a save.
final class LookElsewhereUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func search(_ words: String, _ arguments: [String] = []) -> XCUIElement {
        app.launchArguments = ["-uiTesting", "-seedSampleData"] + arguments
        app.launch()
        app.buttons["searchButton"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(words)
        return field
    }

    private func clear(_ field: XCUIElement) {
        field.buttons["Clear text"].tap()
    }

    private func shoot(_ name: String) {
        sleep(1)
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAKeptSearchIsFoundByItsWordsAfterFoundIt() {
        let field = search("zebra sofa")
        let keep = app.buttons["keepLooking"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        keep.tap()
        XCTAssertTrue(app.staticTexts["Still looking for “zebra sofa”"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["When you have it, add it to Olmi. Then tap Found It in Search, and these words will find it."].exists)

        clear(field)
        XCTAssertTrue(app.staticTexts["Still looking for"].waitForExistence(timeout: 3))
        // Removing can be taken back.
        app.buttons["Remove “zebra sofa”"].tap()
        XCTAssertTrue(app.staticTexts["Removed “zebra sofa”"].waitForExistence(timeout: 3))
        app.buttons["Undo"].tap()
        // A tap on the words searches them again.
        app.buttons["keptSearch"].tap()
        XCTAssertTrue(app.staticTexts["Still looking for “zebra sofa”"].waitForExistence(timeout: 3))
        clear(field)
        app.buttons["foundIt"].tap()
        let pick = app.buttons["One-pan lemon orzo dinner in 25 minutes!"]
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        pick.tap()
        XCTAssertTrue(app.staticTexts["“zebra sofa” now finds it"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Still looking for"].exists)

        field.tap()
        field.typeText("zebra sofa")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Recipe: One-pan")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Nothing for “zebra sofa”"].exists)
        XCTAssertFalse(keep.exists)
    }

    func testAPriceNothingFitsIsSaidAndOnlyAPriceIsNotKept() {
        let field = search("over $100000")
        XCTAssertTrue(app.staticTexts["Nothing over $100,000"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Closest matches"].exists)
        XCTAssertFalse(app.buttons["keepLooking"].exists)
        clear(field)
        field.typeText("jacket over $100000")
        XCTAssertTrue(app.buttons["keepLooking"].waitForExistence(timeout: 5))
    }

    func testDesignLookElsewhereLight() { photograph("light") }
    func testDesignLookElsewhereDark() { photograph("dark", "-forceDarkMode") }
    func testDesignLookElsewhereLargestText() { photograph("largest", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL") }

    private func photograph(_ mode: String, _ arguments: String...) {
        let field = search("green sofa", arguments)
        let keep = app.buttons["keepLooking"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        shoot("\(mode)-1-offered")
        if !keep.isHittable { app.swipeUp() }
        keep.tap()
        shoot("\(mode)-2-kept")
        clear(field)
        XCTAssertTrue(app.buttons["foundIt"].waitForExistence(timeout: 5))
        shoot("\(mode)-3-list")
        if !app.buttons["foundIt"].isHittable { app.swipeUp() }
        app.buttons["foundIt"].tap()
        XCTAssertTrue(app.staticTexts["Tap the one you found."].waitForExistence(timeout: 5))
        shoot("\(mode)-4-pick")
        app.buttons["Cancel"].tap()
        field.tap()
        field.typeText("zzqx")
        XCTAssertTrue(app.staticTexts["Nothing for “zzqx”"].waitForExistence(timeout: 5))
        let looked = NSPredicate(format: "label MATCHES %@", "Olmi looked through all [0-9]+ saves\\. Try another word, or maybe it was never saved\\.")
        XCTAssertTrue(app.staticTexts.matching(looked).firstMatch.waitForExistence(timeout: 5))
        // With the largest text the button starts under the keyboard.
        if !keep.isHittable { app.swipeUp() }
        shoot("\(mode)-5-nothing")
        clear(field)
        field.tap()
        field.typeText("jacket over $1000")
        XCTAssertTrue(app.staticTexts["Nothing over $1,000"].waitForExistence(timeout: 5))
        shoot("\(mode)-6-price")
    }
}

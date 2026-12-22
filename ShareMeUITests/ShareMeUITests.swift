import StoreKitTest
import XCTest

/// Walks the main flows on a seeded library and saves screenshots for visual review.
/// Set `TEST_RUNNER_SCREENSHOT_DIR` when running xcodebuild to write PNGs to disk.
final class ShareMeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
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
        XCTAssertTrue(app.staticTexts["Share it to yourself"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("10-library")

        // Recipe detail
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'lemon orzo'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ingredients"].waitForExistence(timeout: 3))
        snapshot("11-recipe")
        app.buttons.matching(NSPredicate(format: "label CONTAINS '1 cup orzo'")).firstMatch.tap()
        app.swipeUp()
        snapshot("12-recipe-steps")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Filter to places
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Places'")).firstMatch.tap()
        sleep(1)
        snapshot("13-places-filter")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place:'")).firstMatch.tap()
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
        XCTAssertTrue(app.staticTexts["Saved to your library"].waitForExistence(timeout: 5))
        snapshot("30-share-sheet")
        let place = app.buttons["Place"]
        place.tap()
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: place)
        wait(for: [selected], timeout: 3)
        XCTAssertFalse(app.buttons["Recipe"].isSelected)
        snapshot("31-share-sheet-recategorized")
    }

    func testDarkModeLibrary() {
        launch(seeded: true, dark: true)
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("20-library-dark")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'lemon orzo'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Ingredients"].waitForExistence(timeout: 3))
        snapshot("21-recipe-dark")
    }

    // MARK: Onboarding and Pro

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-uiTesting"] + arguments
        app.launch()
    }

    private func button(beginning prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Scrolls until something is on screen, clear of the search field and the navigation bar, and has stopped moving.
    /// A touch while the list is still moving, or under either bar, does nothing.
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5), file: file, line: line)
        for _ in 0..<5 where !element.exists || element.frame.midY > app.frame.height * 0.8 {
            app.swipeUp()
            sleep(1)
        }
        // One swipe can go past it, under the navigation bar.
        for _ in 0..<3 where element.frame.midY < 140 {
            app.swipeDown(velocity: .slow)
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

    func testOnboardingThenPaywallThenOfferOnce() {
        launch("-showOnboarding", "-samplePrices")
        let next = app.buttons["onboardingContinue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        snapshot("40-onboarding-welcome")
        next.tap()

        XCTAssertTrue(button(beginning: "Recipes").waitForExistence(timeout: 3))
        XCTAssertFalse(next.isEnabled, "needs an answer before continuing")
        button(beginning: "Recipes").tap()
        button(beginning: "Places").tap()
        snapshot("41-onboarding-interests")
        next.tap()
        button(beginning: "I take screenshots").tap()
        snapshot("42-onboarding-habit")
        next.tap()
        XCTAssertTrue(app.buttons["Try It Now"].waitForExistence(timeout: 3))
        sleep(1)
        snapshot("43-onboarding-how")
        next.tap()
        sleep(1)
        snapshot("44-onboarding-ready")
        next.tap()

        let close = app.buttons["closePaywall"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Cook what you save"].exists, "headline follows the first interest")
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
        XCTAssertTrue(app.staticTexts["Share it to yourself"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(decline.exists)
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
        XCTAssertTrue(app.staticTexts["Share it to yourself"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["Manage Subscription"].waitForExistence(timeout: 5))
        snapshot("47-settings-pro")
    }

    func testFreePlanLimitsAndGroceries() {
        launch("-seedSampleData", "-samplePrices")
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5))
        button(beginning: "Recipe: One-pan").tap()
        app.buttons["2×"].tap()
        XCTAssertTrue(app.staticTexts["Cook for any number"].waitForExistence(timeout: 3))
        app.buttons["closePaywall"].tap()
        XCTAssertTrue(button(beginning: "1 cup orzo").waitForExistence(timeout: 3), "a blocked change must not half-apply")
    }

    func testProScalesAndCombinesGroceries() {
        launch("-seedSampleData", "-forcePro")
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5))
        button(beginning: "Recipe: One-pan").tap()
        app.buttons["2×"].tap()
        XCTAssertTrue(button(beginning: "2 cups orzo").waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["4 servings"].exists || app.otherElements["4 servings"].exists, "servings scale too")
        snapshot("50-recipe-scaled")
        app.swipeUp()
        app.buttons["addToGroceries"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        openCard("Recipe: Brown butter")
        let add = app.buttons["addToGroceries"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for _ in 0..<4 where !add.isHittable { app.swipeUp() }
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

    func testDeleteCanBeUndone() {
        launch("-seedSampleData")
        let mug = button(beginning: "Shopping:")
        reveal(mug)
        mug.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 3), "no menu for the card at \(mug.frame)")
        app.buttons["Delete"].tap()
        let undo = app.buttons["undoDelete"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        XCTAssertFalse(mug.exists)
        let search = app.searchFields.firstMatch
        let settled = expectation(for: NSPredicate { _, _ in undo.exists && !undo.frame.intersects(search.frame) }, evaluatedWith: undo)
        settled.expectationDescription = "banner must come to rest clear of the search field"
        wait(for: [settled], timeout: 4)
        snapshot("53-undo")
        undo.tap()
        XCTAssertTrue(mug.waitForExistence(timeout: 3))
    }

    func testScreenshotIsReadIntoARecipe() {
        launch("-importSampleScreenshot")
        let recipe = button(beginning: "Recipe: Miso butter noodles")
        XCTAssertTrue(recipe.waitForExistence(timeout: 30))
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
        XCTAssertTrue(button(beginning: "Recipe: Crispy chili eggs").waitForExistence(timeout: 5))
        openCard("Recipe: Crispy chili eggs")
        XCTAssertTrue(button(beginning: "1 tbsp chili crisp").waitForExistence(timeout: 3))
        snapshot("62-from-instagram")
    }

    func testCollections() {
        launch("-seedSampleData")
        let place = button(beginning: "Place: Devoci")
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        place.press(forDuration: 1.2)
        app.buttons["Collections"].tap()
        let field = app.textFields["newCollectionField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("Brooklyn weekend\n")
        XCTAssertTrue(button(beginning: "Brooklyn weekend").waitForExistence(timeout: 3))
        snapshot("63-collection-picker")
        app.buttons["Done"].firstMatch.tap()

        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Brooklyn weekend'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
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
        app.buttons["Collection Options"].tap()
        app.buttons["Delete Collection"].tap()
        let confirm = app.buttons.matching(identifier: "Delete Collection").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertTrue(button(beginning: "Recipe:").waitForExistence(timeout: 5), "deleting a collection keeps what was in it")
    }

    // MARK: Coming back to saves

    func testForgottenSavesComeBack() {
        launch("-seedSampleData")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        let catchUp = app.buttons["catchUp"]
        XCTAssertEqual(catchUp.label, "Catch Up (4)")
        catchUp.tap()

        let plan = app.buttons["catchUpPlan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 3))
        sleep(1)
        snapshot("70-catch-up")
        plan.tap()
        app.buttons["Tomorrow Evening"].tap()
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

    func testDinnerLastsTheEvening() {
        launch("-seedSampleData", "-clock", "20:45")
        let headline = app.staticTexts["picksHeadline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "What’s for Dinner?")
        let pick = button(beginning: "Good for tonight: One-pan")
        pick.tap()
        XCTAssertTrue(app.staticTexts["Ingredients"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // Looking at it doesn't lose it.
        XCTAssertTrue(pick.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "What’s for Dinner?")
        sleep(1)
        snapshot("75-dinner-question")
        app.buttons["makeItTonight"].firstMatch.tap()

        let dinner = button(beginning: "Tonight’s dinner: One-pan")
        XCTAssertTrue(dinner.waitForExistence(timeout: 5))
        XCTAssertEqual(headline.label, "Dinner’s Planned")
        XCTAssertFalse(app.buttons["makeItTonight"].exists)
        let noAlert = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'There’s no alert to come'")).firstMatch
        XCTAssertTrue(noAlert.exists)
        sleep(1)
        snapshot("76-dinner-planned")
        openCard("Tonight’s dinner: One-pan")
        XCTAssertTrue(app.buttons["planItem"].label.hasPrefix("Planned for"))
        XCTAssertTrue(noAlert.waitForExistence(timeout: 3))
    }

    func testPlanningAndPlaying() {
        launch("-seedSampleData")
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5))
        openCard("Trip:")
        XCTAssertTrue(app.staticTexts["More Like This"].waitForExistence(timeout: 5))
        let plan = app.buttons["planItem"]
        plan.tap()
        app.buttons["Tomorrow Evening"].tap()
        let planned = expectation(for: NSPredicate(format: "label BEGINSWITH 'Planned for'"), evaluatedWith: plan)
        wait(for: [planned], timeout: 3)
        snapshot("72-planned")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // A real public video. Whether it plays depends on the network, so only the app's part is checked.
        app.buttons["addButton"].tap()
        let field = app.textFields["addLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("https://www.youtube.com/watch?v=jNQXAC9IVRw")
        app.buttons["confirmAddButton"].tap()
        for _ in 0..<5 where !app.navigationBars["ShareMe"].isHittable { sleep(1) }
        // The title is the video's once it has been read, and the site's until then.
        let video = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'zoo' OR label CONTAINS[c] 'youtube'")).firstMatch
        for _ in 0..<6 where !video.exists || !video.isHittable {
            app.swipeDown()
            sleep(1)
        }
        if !video.exists { snapshot("73-video-missing") }
        XCTAssertTrue(video.exists)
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
        for _ in 0..<6 where !ad.exists || ad.frame.maxY > app.frame.height * 0.9 { app.swipeUp() }
        XCTAssertTrue(ad.exists)
        XCTAssertTrue(app.staticTexts["Sponsored · Example Pasta Co."].exists)
        sleep(1)
        snapshot("80-suggestion")

        let options = app.buttons["suggestionOptions"]
        options.tap()
        app.buttons["Why This Suggestion?"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'mention orzo and parmesan'")).firstMatch.waitForExistence(timeout: 3))
        snapshot("81-why-this")
        app.buttons["OK"].tap()
        options.tap()
        app.buttons["Hide This"].tap()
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
               "picks=off,planning=off,catchUp=off,weeklyReminder=off,playPosts=off,moreLikeThis=off,collections=off,groceries=off,pro=off")
        XCTAssertTrue(app.navigationBars["ShareMe"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["picksHeadline"].exists)
        XCTAssertFalse(app.buttons["groceriesButton"].exists)
        openCard("Recipe: One-pan")
        for identifier in ["showPost", "planItem", "addToGroceries"] { XCTAssertFalse(app.buttons[identifier].exists, identifier) }
        // With nothing on sale, nothing is locked.
        app.buttons["2×"].tap()
        XCTAssertTrue(button(beginning: "2 cups orzo").waitForExistence(timeout: 3))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["proRow"].exists)
    }

    // MARK: Permission for AI

    private func addCaptionOnlyAICouldFollow() {
        XCTAssertTrue(app.buttons["emptyAddButton"].waitForExistence(timeout: 5))
        app.buttons["emptyAddButton"].tap()
        let field = app.textFields["addLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("The creamiest pasta recipe you will make all winter, you simmer it all in one pot and it is so good")
        app.buttons["confirmAddButton"].tap()
    }

    func testNothingIsReadByAIWithoutPermission() {
        // Free: the question comes with the tap, and saying no leaves everything as it was.
        launch("-sampleDeepRead")
        addCaptionOnlyAICouldFollow()
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'creamiest'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["aiQuestion"].exists, "nothing is automatic on the free plan")
        card.tap()
        let deepRead = app.buttons["deepRead"]
        XCTAssertTrue(deepRead.waitForExistence(timeout: 10))
        for _ in 0..<4 where !deepRead.isHittable { app.swipeUp() }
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

    // MARK: Finishing a recipe

    private func field(_ identifier: String) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    /// Saves a caption that says it's a recipe but doesn't include one, and opens it.
    private func openRecipeWithNothingRead() {
        XCTAssertTrue(app.buttons["emptyAddButton"].waitForExistence(timeout: 5))
        app.buttons["emptyAddButton"].tap()
        let link = app.textFields["addLinkField"]
        XCTAssertTrue(link.waitForExistence(timeout: 3))
        link.typeText("Creamy tuscan chicken dinner, full recipe in my video #recipe")
        app.buttons["confirmAddButton"].tap()
        XCTAssertTrue(button(beginning: "Recipe:").waitForExistence(timeout: 10))
        openCard("Recipe:")
    }

    private func revealInItem(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<5 where !element.exists || element.frame.maxY > app.frame.height * 0.9 { app.swipeUp() }
        XCTAssertTrue(element.exists, file: file, line: line)
    }

    func testFinishingARecipe() {
        launch(seeded: false)
        openRecipeWithNothingRead()
        let paste = app.buttons["pasteRecipe"]
        revealInItem(paste)
        XCTAssertTrue(app.buttons["chooseRecipeScreenshot"].exists)
        snapshot("90-recipe-empty")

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
        app.buttons["More"].firstMatch.tap()
        app.buttons["Read Again"].tap()
        sleep(3)
        XCTAssertTrue(chicken.exists)

        // Cancel asks first, and changes nothing.
        app.buttons["More"].firstMatch.tap()
        app.buttons["Edit Recipe"].tap()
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
        app.buttons["More"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Read Again"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Edit Recipe"].exists)
    }

    // MARK: Large text

    func testLargeText() {
        launch("-seedSampleData", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
        XCTAssertTrue(app.staticTexts["picksHeadline"].waitForExistence(timeout: 5))
        sleep(1)
        snapshot("17-large-text")
        openCard("Recipe: One-pan")
        snapshot("18-large-text-recipe")
    }
}

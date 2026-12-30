import XCTest

final class ReadingTests: XCTestCase {
    @MainActor
    func testSampleComparisonAndScanFallback() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        let sample = app.buttons["sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        capture("Home")
        sample.tap()
        let next = app.buttons["next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["previous"].isEnabled)
        XCTAssertTrue(app.segmentedControls.buttons["Reflow"].isSelected)
        reveal(app)
        app.segmentedControls.buttons["PDF"].tap()
        reveal(app)
        app.buttons["bounds"].tap()
        capture("Line bounds")
        reveal(app)
        app.segmentedControls.buttons["Text"].tap()
        capture("Text")
        XCTAssertTrue(app.staticTexts["extraction"].label.contains("The quiet hour"))
        reveal(app)
        app.buttons["next"].tap()
        XCTAssertTrue(app.staticTexts["extraction"].label.contains("Two columns"))
        reveal(app)
        app.buttons["next"].tap()
        XCTAssertFalse(app.buttons["next"].isEnabled)
        XCTAssertTrue(app.staticTexts["No selectable text"].exists)
        reveal(app)
        app.buttons["Show original"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["PDF"].isSelected)
        reveal(app)
        app.buttons["previous"].tap()
        XCTAssertTrue(app.buttons["next"].isEnabled)
        reveal(app)
        app.buttons["Page 2 of 3"].tap()
        let field = app.alerts.textFields.firstMatch
        field.tap()
        field.typeText("1")
        app.alerts.buttons["Go"].tap()
        XCTAssertTrue(app.buttons["Page 1 of 3"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["previous"].isEnabled)
        reveal(app)
        app.buttons["close"].tap()
        XCTAssertTrue(app.buttons["book"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testReflowAndOriginalStayOnTheSameSourcePage() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        let sample = app.buttons["sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        sample.tap()
        let reflow = app.segmentedControls.buttons["Reflow"]
        XCTAssertTrue(reflow.waitForExistence(timeout: 5))
        reflow.tap()
        XCTAssertTrue(app.staticTexts["The quiet hour"].waitForExistence(timeout: 4))
        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'At six' AND label ENDSWITH 'the bakery.'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        capture("Reflow")
        reveal(app)
        app.buttons["next"].tap()
        let left = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'First, read' AND label ENDSWITH 'turns east.'")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 4))
        XCTAssertFalse(first.exists)
        capture("Reflow columns")
        reveal(app)
        app.segmentedControls.buttons["PDF"].tap()
        XCTAssertTrue(app.buttons["Page 2 of 3"].exists)
        reveal(app)
        reflow.tap()
        reveal(app)
        app.buttons["next"].tap()
        XCTAssertTrue(app.staticTexts["Original · No selectable text"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Page 3 of 3"].exists)
        XCTAssertFalse(left.exists)
        reveal(app)
        app.buttons["previous"].tap()
        XCTAssertTrue(left.waitForExistence(timeout: 4))
    }

    @MainActor
    func testSourcePagePeekDismissalPreservesReflowPosition() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        let sample = app.buttons["sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        sample.tap()
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'At six' AND label ENDSWITH 'the bakery.'")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        reveal(app)
        let source = app.buttons["sourcePeek"]
        XCTAssertTrue(source.waitForExistence(timeout: 3))
        source.tap()
        XCTAssertTrue(app.staticTexts["Source page 1"].waitForExistence(timeout: 4))
        let close = app.buttons["closeSourcePeek"]
        XCTAssertTrue(close.waitForExistence(timeout: 3))
        close.tap()
        XCTAssertTrue(paragraph.waitForExistence(timeout: 4))
        XCTAssertTrue(app.segmentedControls.buttons["Reflow"].isSelected)
        XCTAssertTrue(app.buttons["Page 1 of 3"].exists)
        app.buttons["Page 1 of 3"].tap()
        let pageField = app.alerts.textFields.firstMatch
        pageField.tap()
        pageField.typeText("2")
        app.alerts.buttons["Go"].tap()
        let pageTwo = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'First, read' AND label ENDSWITH 'turns east.'")).firstMatch
        XCTAssertTrue(pageTwo.waitForExistence(timeout: 4))
        let pageTwoSource = app.buttons["sourcePeek"]
        pageTwoSource.tap()
        XCTAssertTrue(app.staticTexts["Source page 2"].waitForExistence(timeout: 4))
        app.buttons["closeSourcePeek"].tap()
        XCTAssertTrue(pageTwo.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Page 2 of 3"].exists)
    }

    @MainActor
    func testBookshelfPersistsProgressUntilConfirmedRemoval() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        let sample = app.buttons["sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        sample.tap()
        let next = app.buttons["next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        reveal(app)
        app.segmentedControls.buttons["PDF"].tap()
        reveal(app)
        app.buttons["next"].tap()
        XCTAssertTrue(app.buttons["Page 2 of 3"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Page 2 of 3"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.segmentedControls.buttons["PDF"].isSelected)
        reveal(app)
        app.buttons["close"].tap()
        app.terminate()
        app.launch()
        let book = app.buttons["book"]
        XCTAssertTrue(book.waitForExistence(timeout: 8))
        XCTAssertTrue(book.label.contains("Page 2 of 3"))
        capture("Bookshelf")
        book.tap()
        XCTAssertTrue(app.buttons["Page 2 of 3"].waitForExistence(timeout: 4))
        reveal(app)
        app.segmentedControls.buttons["Text"].tap()
        XCTAssertTrue(app.staticTexts["extraction"].label.contains("Two columns"))
        reveal(app)
        app.buttons["close"].tap()
        let remove = app.buttons["remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 3))
        remove.tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(book.exists)
        remove.tap()
        app.buttons["Remove book"].tap()
        XCTAssertTrue(sample.waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        XCTAssertFalse(book.exists)
    }

    @MainActor
    func testShelfTagsCanBeEditedFilteredAndRestored() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        let sample = app.buttons["sample"]
        XCTAssertTrue(sample.waitForExistence(timeout: 8))
        sample.tap()
        XCTAssertTrue(app.staticTexts["The quiet hour"].waitForExistence(timeout: 5))
        reveal(app)
        app.buttons["close"].tap()
        let editTags = app.buttons["editTags"]
        XCTAssertTrue(editTags.waitForExistence(timeout: 5))
        editTags.tap()
        let input = app.textFields["tagInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        input.tap()
        input.typeText("Reading, Research")
        app.buttons["saveTags"].tap()
        XCTAssertTrue(app.staticTexts["bookTag-Reading"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["filter-Research"].exists)
        app.buttons["filter-Research"].tap()
        XCTAssertTrue(app.buttons["book"].waitForExistence(timeout: 3))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["bookTag-Reading"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["filter-Research"].exists)
        app.buttons["filter-all"].tap()
    }

    @MainActor
    func testPagesAppearanceAndPassageRestoration() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.staticTexts["The quiet hour"].waitForExistence(timeout: 5))
        reveal(app)
        app.buttons["appearance"].tap()
        app.buttons["Dark"].tap()
        for _ in 0..<5 { app.buttons["larger"].tap() }
        capture("Appearance")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["sheetCounter"].waitForExistence(timeout: 4))
        let initial = app.staticTexts["sheetCounter"].label
        app.swipeLeft()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", initial),
            object: app.staticTexts["sheetCounter"]
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 4), .completed)
        let current = app.staticTexts["sheetCounter"].label
        let ending = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Text view.'")).firstMatch
        XCTAssertTrue(ending.waitForExistence(timeout: 3))
        capture("Dark page")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap()
        XCTAssertTrue(waitForLabel(app.staticTexts["sheetCounter"], initial))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(waitForLabel(app.staticTexts["sheetCounter"], current))
        XCUIDevice.shared.orientation = .landscapeLeft
        let anchoredLine = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'woke,'")).firstMatch
        XCTAssertTrue(anchoredLine.waitForExistence(timeout: 5))
        capture("Landscape anchor")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(ending.waitForExistence(timeout: 4))
        reveal(app)
        app.segmentedControls.buttons["PDF"].tap()
        reveal(app)
        app.segmentedControls.buttons["Reflow"].tap()
        XCTAssertTrue(waitForLabel(app.staticTexts["sheetCounter"], current))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["sheetCounter"].waitForExistence(timeout: 8))
        XCTAssertTrue(waitForLabel(app.staticTexts["sheetCounter"], current))
        reveal(app)
        app.buttons["appearance"].tap()
        app.segmentedControls.buttons["Scroll"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.scrollViews["continuous"].waitForExistence(timeout: 4))
        for _ in 0..<6 where !app.buttons["Page 2 of 3"].exists {
            app.swipeUp()
        }
        XCTAssertTrue(app.buttons["Page 2 of 3"].waitForExistence(timeout: 6))
        capture("Continuous reading")
        reveal(app)
        app.buttons["appearance"].tap()
        app.segmentedControls.buttons["Paged"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["sheetCounter"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testImmersiveChromeContentsAppearanceAndResumeTint() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.staticTexts["The quiet hour"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["chapterProgressBar"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["chapterStatus"].label.contains("The quiet hour"))
        reveal(app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["next"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["chapterProgressBar"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 3))
        app.buttons["contents"].tap()
        XCTAssertTrue(app.buttons["Page 2"].waitForExistence(timeout: 3))
        app.buttons["Page 2"].tap()
        XCTAssertTrue(app.buttons["Page 2 of 3"].waitForExistence(timeout: 4))
        reveal(app)
        app.buttons["appearance"].tap()
        XCTAssertTrue(app.switches["autoAppearance"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.switches["contextTintOption"].exists)
        XCTAssertFalse(app.switches["returnSweep"].exists)
        XCTAssertTrue(app.switches["edgeBrightness"].exists)
        XCTAssertTrue(app.staticTexts["readingFocusGuidance"].exists)
        let brightness = app.switches["edgeBrightness"]
        for _ in 0..<4 where !brightness.isHittable { app.swipeUp() }
        brightness.tap()
        XCTAssertEqual(brightness.value as? String, "1")
        capture("Reading settings")
        app.buttons["Done"].tap()
        app.terminate()
        app.launch()
        let tint = app.buttons["contextTint"]
        XCTAssertTrue(tint.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons["Page 2 of 3"].label, "Page 2 of 3")
        tint.tap()
        XCTAssertTrue(tint.waitForNonExistence(timeout: 2))
        reveal(app)
        app.buttons["close"].tap()
        XCTAssertTrue(app.buttons["book"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testComfortPreviewAndPreset() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 5))
        app.buttons["appearance"].tap()
        XCTAssertTrue(app.buttons["Sage"].waitForExistence(timeout: 4))
        capture("Initial preview")
        app.buttons["Sage"].tap()
        app.buttons["readerFont"].tap()
        app.buttons["Palatino"].tap()
        let texture = app.switches["texture"]
        texture.tap()
        XCTAssertEqual(texture.value as? String, "1")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.85)).press(forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.46)),
            withVelocity: .slow, thenHoldForDuration: 0.25)
        for label in ["Text contrast", "Letter spacing", "Word spacing", "Paragraph spacing"] {
            let slider = app.sliders[label]
            XCTAssertTrue(slider.exists)
            if !slider.isHittable { app.swipeUp() }
            slider.adjust(toNormalizedSliderPosition: 0.65)
        }
        capture("Spaced preview")
        app.buttons["presets"].tap()
        app.buttons["Save current settings…"].tap()
        let field = app.alerts.textFields.firstMatch
        field.tap()
        field.typeText("Garden")
        app.alerts.buttons["Save"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 4))
        capture("Garden reader")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 8))
        app.buttons["appearance"].tap()
        XCTAssertTrue(app.buttons["Sage"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Sage"].isSelected)
        app.buttons["Midnight"].tap()
        texture.tap()
        capture("Midnight preview")
        app.buttons["presets"].tap()
        app.buttons["Garden"].tap()
        XCTAssertTrue(app.buttons["Sage"].isSelected)
        XCTAssertEqual(texture.value as? String, "1")
    }

    @MainActor
    func testReadingSettingsExposeFocusControls() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        reveal(app)
        app.buttons["appearance"].tap()

        XCTAssertTrue(app.sliders["focusPosition"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.sliders["focusBoldness"].exists)
        XCTAssertTrue(app.sliders["focusBackgroundOpacity"].exists)
        XCTAssertTrue(app.sliders["focusFontScale"].exists)
        let cinematic = app.switches["cinematic"]
        XCTAssertEqual(cinematic.value as? String, "1")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 4))
        capture("Cinematic paged")
        app.buttons["appearance"].tap()
        app.segmentedControls.buttons["Scroll"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.scrollViews["continuous"].waitForExistence(timeout: 4))
        capture("Cinematic scrolling")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.68))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.52))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.9)
        capture("Cinematic next paragraph")
        end.press(forDuration: 0.1, thenDragTo: start, withVelocity: .slow, thenHoldForDuration: 0.9)
        capture("Cinematic previous paragraph")
        app.swipeUp()
        capture("Cinematic after scroll")
        app.swipeDown()
        reveal(app)
        app.buttons["appearance"].tap()
        cinematic.tap()
        XCTAssertEqual(cinematic.value as? String, "0")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 4))
        capture("Standard scrolling")
    }

    @MainActor
    func testSelectHighlightReopenAndDelete() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'At six'")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 6))
        paragraph.press(forDuration: 0.8)
        let save = app.buttons["saveHighlight"]
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        capture("Select passage")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 4))
        capture("Saved highlight")
        app.buttons["next"].tap()
        app.terminate()
        app.launch()
        let menu = app.buttons["highlightMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        app.buttons["Highlights"].tap()
        let row = app.buttons["highlightRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("At six"))
        XCTAssertTrue(app.buttons["exportHighlights"].exists)
        capture("Highlights browser")
        row.tap()
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        menu.tap()
        app.buttons["Highlights"].tap()
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        XCTAssertFalse(app.buttons["exportHighlights"].exists)
    }

    @MainActor
    func testInlineFiguresInPagesAndScroll() throws {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["TEST_FIGURES"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        let images = app.images.matching(identifier: "Source figure, page 1")
        let illustration = images.element(boundBy: 0)
        let equation = images.element(boundBy: 1)
        let close = app.buttons["Close figure"]
        let enlarged = app.images["Enlarged figure"]
        guard illustration.waitForExistence(timeout: 6) else {
            capture("Missing illustration")
            XCTFail(String(app.debugDescription.prefix(3500)))
            return
        }
        capture("Paged illustrations")
        let original = illustration.frame
        illustration.tap()
        guard close.waitForExistence(timeout: 4) else { capture("Failed to open"); XCTFail("Figure did not open"); return }
        XCTAssertTrue(enlarged.waitForExistence(timeout: 3))
        let fitted = enlarged.frame
        capture("Fitted illustration")
        enlarged.doubleTap()
        XCTAssertGreaterThan(enlarged.frame.width, fitted.width * 1.5)
        capture("Zoomed illustration")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertEqual(enlarged.frame.width, fitted.width, accuracy: 2)
        enlarged.swipeDown()
        XCTAssertTrue(close.waitForNonExistence(timeout: 4))
        XCTAssertTrue(illustration.waitForExistence(timeout: 4))
        XCTAssertEqual(illustration.frame.minY, original.minY, accuracy: 2)
        if !app.buttons["appearance"].exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86)).tap() }
        app.buttons["appearance"].tap()
        app.segmentedControls.buttons["Scroll"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.scrollViews["continuous"].waitForExistence(timeout: 5))
        guard equation.waitForExistence(timeout: 4) else { capture("Missing equation"); XCTFail("No equation"); return }
        let top = equation.frame.minY
        capture("Scroll figures")
        equation.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        capture("Equation viewer")
        let width = enlarged.frame.width
        enlarged.pinch(withScale: 2, velocity: 2)
        XCTAssertGreaterThan(enlarged.frame.width, width * 1.2)
        enlarged.swipeLeft()
        XCTAssertTrue(close.exists)
        close.tap()
        XCTAssertTrue(equation.waitForExistence(timeout: 4))
        XCTAssertEqual(equation.frame.minY, top, accuracy: 2)
    }

    @MainActor
    func testScrollSelectionCopyAndShare() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.buttons["appearance"].waitForExistence(timeout: 5))
        app.buttons["appearance"].tap()
        app.segmentedControls.buttons["Scroll"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.scrollViews["continuous"].waitForExistence(timeout: 5))
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'At six'")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        paragraph.press(forDuration: 0.8)
        let copy = app.buttons["copySelection"]
        XCTAssertTrue(copy.waitForExistence(timeout: 4))
        copy.tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 4))
        paragraph.press(forDuration: 0.8)
        app.buttons["saveHighlight"].tap()
        XCTAssertTrue(copy.waitForNonExistence(timeout: 4))
        capture("Scroll highlight")
        app.buttons["highlightMenu"].tap()
        app.buttons["Highlights"].tap()
        app.buttons["exportHighlights"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 6) || app.staticTexts["Highlights.md"].exists)
        capture("Markdown share")
    }

    @MainActor
    func testWordLookupCardOutsideTapDismisses() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'At six' AND label CONTAINS 'bakery.'")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        paragraph.doubleTap()
        let close = app.buttons["closeLookup"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testReflowCanvasRemainsAfterChromeToggle() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        let paragraph = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'At six' AND label ENDSWITH 'the bakery.'")).firstMatch
        XCTAssertTrue(paragraph.waitForExistence(timeout: 5))
        capture("Canvas with chrome")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["next"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(paragraph.waitForExistence(timeout: 3))
        capture("Canvas without chrome")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 3))
        XCTAssertTrue(paragraph.waitForExistence(timeout: 3))
        capture("Canvas after chrome returns")
    }

    @MainActor
    func testChromeHidesAutomaticallyWhileProgressLineStays() {
        let app = XCUIApplication()
        app.launchEnvironment["TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["TEST_AUTO_HIDE"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["sample"].waitForExistence(timeout: 8))
        app.buttons["sample"].tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["next"].waitForNonExistence(timeout: 9))
        XCTAssertTrue(app.descendants(matching: .any)["chapterProgressBar"].exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 3))
    }

    @MainActor
    private func waitForLabel(_ element: XCUIElement, _ expected: String, timeout: TimeInterval = 4) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", expected),
            object: element
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    @MainActor
    private func reveal(_ app: XCUIApplication) {
        for _ in 0..<3 {
            if app.buttons["next"].exists { return }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.buttons["next"].waitForExistence(timeout: 2))
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

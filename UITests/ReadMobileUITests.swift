import XCTest

/// Local examples only. No token, no network.
final class ReadMobileUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--demo", "-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-direct", "NO",
                               "-fiveStyle", "2", "-images", "0", "-swipe.left", "read,keep", "-swipe.right", "later,share"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Feeds"].waitForExistence(timeout: 15))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    private func text(_ part: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    private func openList(_ name: String) { row(name).tap() }

    func testRejectsInsecureServerBeforeConnecting() {
        app.buttons["Einstellungen"].tap()
        let address = app.textFields["server-address"]
        let token = app.secureTextFields["server-token"]
        let connect = app.buttons["connect"]
        for _ in 0..<3 where !address.isHittable { app.swipeUp() }
        XCTAssertFalse(connect.isEnabled)
        address.tap()
        address.typeText("http://read.example.test")
        XCTAssertFalse(connect.isEnabled)
        token.tap()
        token.typeText("fixture")
        XCTAssertTrue(connect.isEnabled)
        connect.tap()
        XCTAssertTrue(text("Die Serveradresse muss").waitForExistence(timeout: 5))
    }

    func testEnglishDemo() {
        app.terminate()
        app.launchArguments = ["--demo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-direct", "NO", "-fiveStyle", "2"]
        app.launch()
        XCTAssertTrue(app.buttons["five"].waitForExistence(timeout: 10))
        app.buttons["five"].tap()
        XCTAssertTrue(row("How a star").waitForExistence(timeout: 5))
    }

    func testFiveEndsQuietlyAndOffersMore() {
        capture("01-home")
        app.buttons["five"].tap()
        XCTAssertTrue(text("noch 20 Min.").waitForExistence(timeout: 5))
        capture("02-five")
        row("Wie ein Stern").tap()
        XCTAssertTrue(app.staticTexts["1 von 5"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(text("noch 16 Min.").waitForExistence(timeout: 5))
        capture("03-five-one-read")

        app.buttons["Mehr"].tap()
        app.buttons["Alle als gelesen markieren"].tap()
        app.buttons["4 als gelesen markieren"].tap()
        XCTAssertTrue(app.staticTexts["Fertig für heute"].waitForExistence(timeout: 5))
        // Skipped articles leave, the one that was read stays.
        XCTAssertTrue(row("Wie ein Stern").exists)
        XCTAssertFalse(row("Tokio").exists)
        capture("04-five-done")

        app.buttons["Genug für heute"].tap()
        XCTAssertTrue(app.staticTexts["Feeds"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["five"].label.contains("Fertig für heute"))
        capture("05-home-done")

        app.buttons["five"].tap()
        app.buttons["Fünf weitere"].tap()
        XCTAssertTrue(row("Ein schmaler Weg").waitForExistence(timeout: 5))
        capture("06-five-more")
    }

    func testMarkAllCanBeUndone() {
        openList("Alle ungelesenen")
        XCTAssertTrue(row("Tokio").waitForExistence(timeout: 5))
        app.buttons["Mehr"].tap()
        app.buttons["Alle als gelesen markieren"].tap()
        app.buttons["8 als gelesen markieren"].tap()
        XCTAssertTrue(app.staticTexts["Alles gelesen"].waitForExistence(timeout: 5))
        app.buttons["Rückgängig"].tap()
        XCTAssertTrue(row("Tokio").waitForExistence(timeout: 5))
    }

    func testLaterWithATimeFromListAndReader() {
        openList("Alle ungelesenen")
        XCTAssertTrue(row("Tokio").waitForExistence(timeout: 5))
        row("Tokio").press(forDuration: 1.2)
        app.buttons["Später lesen"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Morgen'")).firstMatch.waitForExistence(timeout: 5))
        capture("07-later-menu")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Morgen'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Für später abgelegt"].waitForExistence(timeout: 5))

        row("Die Kamera").tap()
        app.buttons["Später lesen"].tap()
        app.buttons["Zeitpunkt wählen …"].tap()
        XCTAssertTrue(app.buttons["Speichern"].waitForExistence(timeout: 5))
        capture("08-later-picker")
        app.buttons["Speichern"].tap()

        XCTAssertTrue(row("Warum gute").waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        openList("Später")
        XCTAssertTrue(row("Tokio").waitForExistence(timeout: 5))
        XCTAssertTrue(row("Die Kamera").exists)
        capture("09-later-list")
    }

    func testSearchFiltersArticles() {
        app.buttons["Artikel durchsuchen"].tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Tokio")
        XCTAssertTrue(row("Tokio").waitForExistence(timeout: 5))
        XCTAssertFalse(row("Die Kamera").exists)
        capture("10-search")
    }

    func testWidgetLinkOpensTheArticle() {
        app.open(URL(string: "readmobile://article/3")!)
        XCTAssertTrue(app.staticTexts["3 von 5"].waitForExistence(timeout: 10))
        app.open(URL(string: "readmobile://five")!)
        XCTAssertTrue(text("noch").waitForExistence(timeout: 10))
    }

    /// The bottom bar changes the list's height. At the end that must not start a loop.
    func testBarStaysCalmAtTheEndOfALongList() {
        app.terminate()
        app.launchArguments.append("--many")
        app.launch()
        openList("Alle ungelesenen")
        XCTAssertTrue(row("Warum gute").waitForExistence(timeout: 5))
        for _ in 0..<14 { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(row("Artikel 90").waitForExistence(timeout: 5))
        // Pull past the end and let it spring back.
        for _ in 0..<3 { app.swipeUp(velocity: .fast) }
        XCTAssertFalse(app.buttons["Suchen"].exists)
        XCTAssertLessThanOrEqual(row("Artikel 90").frame.maxY, app.frame.maxY)
        capture("11-end-of-list")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(app.buttons["Suchen"].waitForExistence(timeout: 3))
    }

    func testReaderFillsTheScreenWhileReading() {
        app.buttons["five"].tap()
        row("Wie ein Stern").tap()
        XCTAssertTrue(app.staticTexts["1 von 5"].waitForExistence(timeout: 5))
        for _ in 0..<6 { app.buttons["Mehr"].tap(); app.buttons["Größer"].tap(); app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)).tap() }
        app.webViews.firstMatch.swipeUp(velocity: .slow)
        XCTAssertTrue(app.buttons["Merken"].waitForNonExistence(timeout: 3))
        capture("12-reader-fullscreen")
        for _ in 0..<4 { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        capture("13-reader-end")
    }
}

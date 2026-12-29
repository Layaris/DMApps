import XCTest

/// Walks through the app as a person would, with a stand-in for the language model, and keeps a
/// picture of every screen. `Scripts/test-interface.sh` starts the stand-in and runs this.
final class InterfaceTests: XCTestCase {
    @MainActor private lazy var app = {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT"]
        return app
    }()
    private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")

    /// The app reads its preferences from the defaults, which launch arguments can stand in for.
    @MainActor private func launch(hasSeenWelcome: Bool = true, live: String = "{}") {
        let preferences = """
            {"hasSeenWelcome": \(hasSeenWelcome), "engine": "custom", "customServer": "http://localhost:8099/v1",
             "customModel": "test", "showsDraft": false, "homeCurrency": "EUR", "target": "it", "live": \(live)}
            """
        let hex = Data(preferences.utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments += ["-preferences", "<\(hex)>"]
        app.launch()
    }

    @MainActor private func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor private func open(_ fixture: String) { app.open(Self.fixtures.appending(path: fixture)) }

    @MainActor private func tab(_ name: String) {
        // On iPad the tabs stand at the top and are not a tab bar.
        let bar = app.tabBars.firstMatch
        let button = (bar.waitForExistence(timeout: 5) ? bar.buttons[name] : app.buttons[name]).firstMatch
        // The bar shrinks to one button when a page is scrolled, and opens again on a tap.
        if !button.waitForExistence(timeout: 5), bar.exists { bar.buttons.firstMatch.tap() }
        XCTAssert(button.waitForExistence(timeout: 10), "No tab \(name)")
        button.tap()
    }

    @MainActor private func text(containing part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor private func expect(_ part: String, _ picture: String, timeout: TimeInterval = 20) {
        let isThere = text(containing: part).waitForExistence(timeout: timeout)
        keep(picture)
        XCTAssert(isThere, "\(picture): nothing says “\(part)”")
    }

    @MainActor func testWelcome() {
        launch(hasSeenWelcome: false)
        expect("Leggi qualsiasi schermata", "welcome")
        app.buttons["Inizia"].tap()
        expect("Avvia la traduzione", "screen")
    }

    @MainActor func testTabs() {
        launch()
        for (index, name) in ["Schermo", "Immagini", "Voce", "Leggi", "Testo"].enumerated() {
            tab(name)
            sleep(1)
            keep("tab-\(index)")
            app.swipeUp()
            keep("tab-\(index)-end")
            app.swipeDown()
        }
    }

    /// The simulator plays the part of the screen; reading, translating and drawing are the real ones.
    @MainActor func testLiveScreen() {
        app.launchEnvironment["SIMULATED_SCREEN"] = Self.fixtures.appending(path: "chat.png").path(percentEncoded: false)
        launch()
        app.buttons["Avvia la traduzione"].tap()
        expect("ingresso principale", "live", timeout: 40)
        // The screen is read again every few seconds and has to say the same.
        for _ in 0..<8 {
            sleep(1)
            XCTAssert(text(containing: "ingresso principale").exists, "The translation went away")
        }
        app.swipeUp()
        keep("live-lines")
        app.buttons["Pausa"].tap()
        XCTAssert(app.buttons["Riprendi"].waitForExistence(timeout: 5))
        app.buttons["Ferma"].tap()
        XCTAssert(app.buttons["Avvia la traduzione"].waitForExistence(timeout: 5))
    }

    /// The window that shows the screen itself, with the translations in the place of the texts.
    @MainActor func testLivePicture() {
        app.launchEnvironment["SIMULATED_SCREEN"] = Self.fixtures.appending(path: "chat.png").path(percentEncoded: false)
        launch(live: #"{"content": "picture", "shape": "tall"}"#)
        app.buttons["Avvia la traduzione"].tap()
        expect("ingresso principale", "live-picture", timeout: 90)
    }

    /// The window over another app, which follows what that app shows. The pictures the simulator
    /// takes of its own screen, with the window on it, stand in for the capture.
    @MainActor func testLiveOverSafari() throws {
        let screen = FileManager.default.temporaryDirectory.appending(path: "screen.png")
        func capture(for seconds: TimeInterval) throws {
            let end = Date(timeIntervalSinceNow: seconds)
            repeat { try XCUIScreen.main.screenshot().pngRepresentation.write(to: screen, options: .atomic) } while Date() < end
        }
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8099/pages/market")!)
        XCTAssert(safari.wait(for: .runningForeground, timeout: 30))
        XCTAssert(safari.webViews.staticTexts.firstMatch.waitForExistence(timeout: 120), "Safari did not load the page")
        sleep(3)
        try capture(for: 0)

        app.launchEnvironment["SIMULATED_SCREEN"] = screen.path(percentEncoded: false)
        launch()
        sleep(2)
        app.buttons["Avvia la traduzione"].tap()
        try capture(for: 3)
        XCUIDevice.shared.press(.home)
        try capture(for: 2)
        safari.activate()
        try capture(for: 10)
        keep("over-safari")
        for step in 1...3 {
            safari.webViews.firstMatch.swipeUp(velocity: .slow)
            try capture(for: 6)
            keep("over-safari-\(step)")
        }
        app.activate()
        sleep(1)
        keep("over-safari-back")
        // The end of the page, which was not on the screen at first.
        for _ in 0..<4 where !text(containing: "Porta via con te").exists { app.swipeUp() }
        keep("over-safari-lines")
        XCTAssert(text(containing: "Porta via con te").exists, "The window did not follow the page")
    }

    @MainActor func testNotification() {
        launch()
        app.buttons["Impostazioni"].firstMatch.tap()
        text(containing: "Notifiche delle altre app").tap()
        sleep(1)
        keep("notifications-guide")
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if app.buttons["Consenti le notifiche"].waitForExistence(timeout: 5) {
            app.buttons["Consenti le notifiche"].tap()
            let allow = home.alerts.buttons.element(boundBy: 1)
            let isAsked = allow.waitForExistence(timeout: 20)
            keep("notifications-permission")
            if isAsked { allow.tap() }
        }
        let example = app.buttons["Invia un esempio"]
        XCTAssert(example.waitForExistence(timeout: 10))
        example.tap()
        let banner = home.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "ingresso principale")).firstMatch
        let isThere = banner.waitForExistence(timeout: 20)
        sleep(1)
        keep("notification")
        XCTAssert(isThere, "No translated notification")
    }

    @MainActor func testText() {
        launch()
        tab("Testo")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("The harbour was silent.")
        expect("Il porto era silenzioso.", "text")
    }

    @MainActor func testImage() {
        launch()
        open("notice.png")
        expect("Avviso di chiusura", "image", timeout: 60)
        text(containing: "Contatteremo").tap()
        expect("Tocca una parola", "line")
        app.buttons["Chiudi"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        keep("images-list")
    }

    @MainActor func testMenu() {
        launch()
        open("menu.png")
        let menu = app.buttons["Leggi come menu"].firstMatch
        XCTAssert(menu.waitForExistence(timeout: 20))
        keep("menu-photo")
        menu.tap()
        expect("Spiedini di pollo misti", "menu")
        app.buttons["Aggiungine uno"].firstMatch.tap()
        keep("menu-order")
    }

    @MainActor func testPriceList() {
        launch()
        open("diner.png")
        expect("Limonata frizzante", "prices", timeout: 60)
    }

    @MainActor func testKeyPoints() {
        launch()
        open("notice.png")
        expect("Avviso di chiusura", "image-text", timeout: 60)
        app.buttons["Punti chiave"].firstMatch.tap()
        expect("Chi ha prenotato", "key-points")
    }

    @MainActor func testBook() {
        launch()
        open("Harbour.txt")
        // The first test of a fresh simulator: the first request may run out of time and be repeated.
        expect("Il porto era silenzioso.", "novel", timeout: 90)
    }

    @MainActor func testComic() {
        launch()
        open("Rain.cbz")
        expect("È ora di andare", "comic", timeout: 60)
    }

    @MainActor func testTranscript() {
        launch()
        open("Meeting.srt")
        expect("Buongiorno a tutti.", "transcript")
        app.buttons["Riassumi"].firstMatch.tap()
        expect("riguardava", "transcript-summary")
    }

    @MainActor func testPage() {
        launch()
        tab("Leggi")
        let field = app.textFields.firstMatch
        XCTAssert(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("https://example.com\n")
        expect("Traduzione di:", "page", timeout: 40)
    }

    @MainActor func testSettings() {
        launch()
        app.buttons["Impostazioni"].firstMatch.tap()
        expect("Stile", "settings")
        for (index, name) in [
            "Motore", "Nomi e storie", "Lingue su questo iPhone", "Spesa", "Tasto Azione, Safari e altre app",
            "Spazio", "Informazioni su ScreenLingo",
        ].enumerated() {
            let row = text(containing: name)
            guard row.waitForExistence(timeout: 5) else { XCTFail("No row \(name)"); continue }
            row.tap()
            sleep(1)
            keep("settings-\(index)")
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    @MainActor func testLargeType() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        launch()
        for (index, name) in ["Schermo", "Immagini", "Voce", "Leggi", "Testo"].enumerated() {
            tab(name)
            sleep(1)
            keep("large-\(index)")
        }
    }

    /// Runs on its own, after `Scripts/test-interface.sh` has made the simulator dark.
    @MainActor func testDarkMode() {
        launch()
        for (index, name) in ["Schermo", "Immagini", "Voce", "Leggi", "Testo"].enumerated() {
            tab(name)
            sleep(1)
            keep("dark-\(index)")
        }
        app.buttons["Impostazioni"].firstMatch.tap()
        expect("Stile", "dark-settings")
        app.buttons["Chiudi"].firstMatch.tap()
        open("notice.png")
        expect("Avviso di chiusura", "dark-image", timeout: 60)
    }
}

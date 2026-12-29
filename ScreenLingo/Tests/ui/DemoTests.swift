import XCTest

/// Played slowly, to be recorded.
final class DemoTests: XCTestCase {
    private let screen = FileManager.default.temporaryDirectory.appending(path: "screen.png")
    @MainActor private var home: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    @MainActor private let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
    private var live = "{}"
    @MainActor private lazy var app = {
        let app = XCUIApplication()
        let preferences = #"{"hasSeenWelcome": true, "engine": "custom", "customServer": "http://localhost:8099/v1", "customModel": "test", "target": "it", "showsDraft": false, "live": LIVE}"#.replacingOccurrences(of: "LIVE", with: live)
        app.launchArguments = ["-AppleLanguages", "(it)", "-AppleLocale", "it_IT", "-preferences", "<\(Data(preferences.utf8).map { String(format: "%02x", $0) }.joined())>"]
        app.launchEnvironment["SIMULATED_SCREEN"] = screen.path(percentEncoded: false)
        return app
    }()

    @MainActor private func capture(for seconds: TimeInterval) throws {
        let end = Date(timeIntervalSinceNow: seconds)
        repeat { try XCUIScreen.main.screenshot().pngRepresentation.write(to: screen, options: .atomic) } while Date() < end
    }

    /// Opens a page and waits until its words are there, which can take minutes here.
    @MainActor private func page(_ name: String, showing words: String) {
        for take in 1...4 {
            XCUIDevice.shared.system.open(URL(string: "http://localhost:8099/pages/\(name)")!)
            _ = safari.wait(for: .runningForeground, timeout: 60)
            for _ in 0..<12 {
                if isShown(words) { sleep(2); return }
                for label in ["Continua", "Non ora", "Chiudi"] { let button = safari.buttons[label].firstMatch; if button.exists, button.isHittable { button.tap(); sleep(1) } }
                sleep(2)
            }
            print("DEMO page \(name) not there, take \(take)")
        }
        XCTFail("The page \(name) does not appear")
    }

    @MainActor private func isShown(_ words: String) -> Bool {
        safari.state == .runningForeground
            && safari.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.exists
    }

    /// Before the recording starts: both apps have been opened once and the page is there.
    @MainActor func testWarmUp() throws {
        page("diner", showing: "しおかぜ"); page("market", showing: "朝市")
        try capture(for: 0)
        app.launch(); sleep(5); app.terminate()
        XCUIDevice.shared.press(.home); sleep(3)
    }

    @MainActor func testNothing() {}

    /// The picture window: the screen itself, with the translations in place of the texts.
    @MainActor func testLivePicture() throws {
        live = #"{"content": "picture", "shape": "tall"}"#
        try testLive()
    }

    @MainActor private func keep(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name; picture.lifetime = .keepAlways; add(picture)
    }

    @MainActor func testLive() throws {
        page("market", showing: "朝市")
        try capture(for: 0)
        XCUIDevice.shared.press(.home)
        sleep(2)
        print("DEMO start \(Date().timeIntervalSince1970)")
        app.launch()
        XCTAssert(app.buttons["Avvia la traduzione"].firstMatch.waitForExistence(timeout: 60))
        sleep(2)
        app.buttons["Avvia la traduzione"].firstMatch.tap()
        try capture(for: 4)
        XCUIDevice.shared.press(.home)
        try capture(for: 2)
        let icon = home.icons["Safari"].firstMatch
        if icon.waitForExistence(timeout: 10) { icon.tap() }
        if !safari.wait(for: .runningForeground, timeout: 15) || !isShown("朝市") { page("market", showing: "朝市") }
        print("DEMO there \(Date().timeIntervalSince1970)")
        try capture(for: 10)
        keep("over")
        for step in 0..<4 {
            let web = safari.webViews.firstMatch
            web.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.62))
                .press(forDuration: 0.05, thenDragTo: web.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.25)), withVelocity: 350, thenHoldForDuration: 0.1)
            try capture(for: 7)
            keep("over-\(step)")
        }
        app.activate()
        try capture(for: 4)
        print("DEMO end \(Date().timeIntervalSince1970)")
    }

    /// The Action button runs the shortcut that takes a screenshot and hands it to ScreenLingo.
    @MainActor func testScreenshot() throws {
        try capture(for: 0)
        app.launch()
        sleep(2)
        page("diner", showing: "しおかぜ")
        print("DEMO start \(Date().timeIntervalSince1970)")
        sleep(2)
        let translated = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "gamberi")).firstMatch
        var isThere = false
        for _ in 0..<3 where !isThere { XCUIDevice.shared.press(.action); print("DEMO pressed \(Date().timeIntervalSince1970)"); isThere = translated.waitForExistence(timeout: 60) }
        print("DEMO translated \(isThere) \(Date().timeIntervalSince1970)")
        XCTAssert(isThere)
        sleep(5)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = "shot-tree"; tree.lifetime = .keepAlways; add(tree)
        for label in ["Mostra l’originale", "Mostra l'originale", "Mostra la traduzione"] {
            let button = app.buttons[label].firstMatch
            if button.exists { button.tap(); sleep(3) }
        }
        sleep(2)
        print("DEMO end \(Date().timeIntervalSince1970)")
    }
}

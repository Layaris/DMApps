import XCTest

final class ProbeTests: XCTestCase {
    @MainActor private var shortcuts: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.shortcuts") }
    @MainActor private var home: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }
    @MainActor private func keep(_ name: String, _ app: XCUIApplication? = nil) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name; picture.lifetime = .keepAlways; add(picture)
        if let app { let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree) }
    }
    @MainActor private func answer(_ name: String, _ labels: [String]) {
        for app in [home, shortcuts] { for label in labels {
            let button = app.buttons[label].firstMatch
            if button.exists, button.isHittable { button.tap(); print("PROBE \(name) tapped \(label)"); return }
        } }
    }
    private let agree = ["Continue", "Get Started", "Not Now", "Open", "Always Allow", "Allow", "Allow Once", "Allow Full Access", "Add Shortcut", "Keep Both"]
    @MainActor private func confirm(_ name: String, steps: Int = 4) {
        for step in 0..<steps { sleep(4); keep("\(name)-\(step)", shortcuts); answer(name, agree) }
    }
    @MainActor private func addFromApp(_ row: String, _ button: String, _ name: String, steps: Int = 4) {
        let app = XCUIApplication(); app.launchArguments = ["-AppleLanguages", "(en)"]
        let preferences = #"{"hasSeenWelcome": true, "engine": "custom", "customServer": "http://localhost:8099/v1", "customModel": "test", "target": "it"}"#
        app.launchArguments += ["-preferences", "<\(Data(preferences.utf8).map { String(format: "%02x", $0) }.joined())>"]
        app.launch()
        app.buttons["Settings"].firstMatch.tap(); sleep(1)
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", row)).firstMatch
        if !line.waitForExistence(timeout: 5) { app.swipeUp() }
        line.tap(); sleep(1); keep("\(name)-guide", app)
        let add = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", button)).firstMatch
        guard add.waitForExistence(timeout: 5) else { return XCTFail("no button") }
        add.tap(); confirm(name, steps: steps)
    }
    @MainActor private func look(_ shortcut: String, _ name: String) {
        shortcuts.terminate(); shortcuts.launch(); sleep(3); answer(name, agree); keep("\(name)-list", shortcuts)
        let more = shortcuts.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "edit", "more")).firstMatch
        let tile = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", shortcut)).firstMatch
        if tile.exists { tile.press(forDuration: 1.3); sleep(1); keep("\(name)-menu", shortcuts)
            let edit = shortcuts.buttons["Edit"].firstMatch; if edit.exists { edit.tap() } } else if more.exists { more.tap() }
        sleep(6); keep("\(name)-view", shortcuts)
        let editor = shortcuts.buttons["Editor"].firstMatch
        if editor.exists { editor.tap(); sleep(5) }
        keep("\(name)-editor", shortcuts)
    }
    @MainActor func test0First() { shortcuts.launch(); sleep(5); answer("first", agree); sleep(2); answer("first", agree); keep("first", shortcuts) }
    @MainActor private func share(_ row: String, _ button: String, _ name: String) {
        addFromApp(row, button, name, steps: 0)
        let app = XCUIApplication()
        let target = app.cells["shareCell"].firstMatch
        XCTAssert(target.waitForExistence(timeout: 20)); sleep(3); keep("\(name)-sheet")
        app.cells.matching(NSPredicate(format: "label == %@", "Shortcuts")).firstMatch.tap()
        let add = shortcuts.buttons["Add Shortcut"].firstMatch
        XCTAssert(add.waitForExistence(timeout: 40)); keep("\(name)-add"); add.tap(); sleep(3); keep("\(name)-added", shortcuts)
    }
    @MainActor func test1Screen() {
        share("Action button", "Translate the whole screen", "screen")
        look("Translate the whole screen", "screen-look")
    }
    @MainActor func test2Action() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences"); settings.terminate(); settings.launch()
        settings.descendants(matching: .any)["Action Button"].firstMatch.tap(); sleep(3)
        for page in 0..<8 {
            keep("action-\(page)", settings)
            let pick = settings.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "shortcut")).firstMatch
            if pick.exists { pick.tap(); sleep(4); keep("action-pick", settings)
                let mine = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Translate the whole")).firstMatch
                if mine.waitForExistence(timeout: 5) { mine.tap(); sleep(2) } else { print("PROBE not offered") }
                keep("action-picked", settings); break }
            settings.swipeLeft(); sleep(1)
        }
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8099/pages/diner")!); sleep(8)
        XCUIDevice.shared.press(.action)
        for step in 0..<9 { sleep(2); keep("run-\(step)", home); answer("run", agree) }
        keep("run-end", XCUIApplication())
    }
    @MainActor func test3Notifications() {
        share("Notifications from other apps", "Translate notifications", "notify")
        look("Translate notifications", "notify-look")
        let app = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "WhatsApp")).firstMatch
        if app.exists { app.tap(); sleep(3); keep("notify-apps", shortcuts) }
    }
}

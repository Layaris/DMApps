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
    @MainActor private func addFromApp(_ row: String, _ button: String, _ name: String) {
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
        add.tap(); confirm(name)
    }
    @MainActor private func look(_ shortcut: String, _ name: String) {
        shortcuts.terminate(); shortcuts.launch(); sleep(3); answer(name, agree); keep("\(name)-list", shortcuts)
        let more = shortcuts.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "edit", "more")).firstMatch
        let tile = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", shortcut)).firstMatch
        if tile.exists { tile.press(forDuration: 1.3); sleep(1); keep("\(name)-menu", shortcuts)
            let edit = shortcuts.buttons["Edit"].firstMatch; if edit.exists { edit.tap() } } else if more.exists { more.tap() }
        sleep(3); keep("\(name)-editor", shortcuts)
    }
    @MainActor func test1Screen() {
        addFromApp("Action button", "Translate the whole screen", "screen")
        look("Translate the whole screen", "screen-look")
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8099/pages/diner")!); sleep(6)
        XCUIDevice.shared.system.open(URL(string: "shortcuts://run-shortcut?name=Translate%20the%20whole%20screen")!)
        for step in 0..<6 { sleep(3); keep("screen-run-\(step)", step == 5 ? XCUIApplication() : home); answer("run", agree) }
    }
    @MainActor func test2Notifications() {
        addFromApp("Notifications from other apps", "Translate notifications", "notify")
        look("Translate notifications", "notify-look")
    }
    @MainActor func test3Screenshots() {
        addFromApp("Action button", "Translate every screenshot", "shots")
        look("Translate every screenshot", "shots-look")
    }
    @MainActor private func importing(_ file: String) {
        XCUIDevice.shared.system.open(URL(string: "shortcuts://import-shortcut?url=http%3A%2F%2Flocalhost%3A8098%2F\(file).shortcut&name=\(file)")!)
        confirm(file); look(file, "\(file)-look")
    }
    @MainActor func test4Many() { importing("many") }
    @MainActor func test5None() { importing("none") }
    @MainActor func test6Messages() { importing("messages") }
    @MainActor func test7ActionButton() {
        print("PROBE action button \(XCUIDevice.shared.hasHardwareButton(.action))")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences"); settings.launch(); sleep(2)
        settings.swipeUp(); keep("settings", settings)
        let row = settings.descendants(matching: .any)["Action Button"].firstMatch
        if row.exists { row.tap(); sleep(3); keep("action-button", settings) }
        home.activate(); XCUIDevice.shared.press(.home)
        let start = home.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.005))
        start.press(forDuration: 0.05, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
        sleep(2); keep("control-center", home)
    }
}

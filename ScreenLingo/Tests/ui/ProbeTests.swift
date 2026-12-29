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
    @MainActor func test0First() {
        shortcuts.launch()
        let library = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "All Shortcuts")).firstMatch
        for _ in 0..<20 { sleep(5); answer("first", agree); if library.exists { break } }
        sleep(5); keep("first", shortcuts); XCUIDevice.shared.press(.home); sleep(2)
    }
    @MainActor private func share(_ row: String, _ button: String, _ name: String) {
        addFromApp(row, button, name, steps: 0)
        let app = XCUIApplication()
        let target = app.cells["shareCell"].firstMatch
        XCTAssert(target.waitForExistence(timeout: 90)); sleep(3); keep("\(name)-sheet")
        app.cells.matching(NSPredicate(format: "label == %@", "Shortcuts")).firstMatch.tap()
        let add = shortcuts.buttons["Add Shortcut"].firstMatch
        XCTAssert(add.waitForExistence(timeout: 240)); keep("\(name)-add"); add.tap(); sleep(10); keep("\(name)-added", shortcuts)
    }
    @MainActor func test1Screen() { share("Action button", "Translate the whole screen", "screen") }
    @MainActor func test6Notifications() {
        share("Notifications from other apps", "Translate notifications", "notify")
        look("Translate notifications", "notify-look")
        let off = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Automation is turned off")).firstMatch
        off.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(5); keep("notify-off", shortcuts)
        for label in ["Turn On", "Turn On Automation", "Enable", "Allow", "Always Allow", "Continue", "Done"] {
            for app in [home, shortcuts] { let button = app.buttons[label].firstMatch; if button.exists, button.isHittable { print("PROBE turn on \(label)"); button.tap(); sleep(4); break } }
        }
        keep("notify-on", shortcuts)
        let plus = shortcuts.descendants(matching: .any)["_array_add_"].firstMatch
        if plus.exists { plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(8) }
        keep("notify-plus", shortcuts)
    }
    @MainActor func test3Action() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences"); settings.terminate(); settings.launch()
        let pick = settings.buttons["Choose a Shortcut…"].firstMatch
        // Settings may come back to the page it was left on.
        let row = settings.buttons["com.apple.settings.actionButton"].firstMatch
        _ = row.waitForExistence(timeout: 30); sleep(3)
        if row.exists, row.frame.minX >= 0 { row.tap(); sleep(5) }
        for turn in 0..<24 { if pick.waitForExistence(timeout: 4) { break }; if turn / 8 % 2 == 0 { settings.swipeLeft() } else { settings.swipeRight() } }
        pick.tap()
        let mine = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Translate the whole")).firstMatch
        let found = mine.waitForExistence(timeout: 90); keep("action-pick", settings)
        if found { mine.tap(); sleep(4) } else {
            let list = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Shortcuts")).firstMatch
            if list.exists { list.tap(); sleep(5); keep("action-list", settings); if mine.exists { mine.tap(); sleep(4) } }
        }
        keep("action-picked", settings)
        XCTAssert(found)
    }
    @MainActor private func run(_ name: String) {
        let app = XCUIApplication()
        let preferences = #"{"hasSeenWelcome": true, "engine": "custom", "customServer": "http://localhost:8099/v1", "customModel": "test", "target": "it"}"#
        app.launchArguments = ["-preferences", "<\(Data(preferences.utf8).map { String(format: "%02x", $0) }.joined())>"]
        app.launch(); sleep(3)
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8099/pages/diner")!); sleep(5)
        XCTAssert(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "しおかぜ")).firstMatch.waitForExistence(timeout: 120)); sleep(3)
        XCUIDevice.shared.press(.action)
        for step in 0..<30 { sleep(2); keep("\(name)-\(step)")
            for label in ["Always Allow", "Allow", "Allow Always"] { let b = home.buttons[label].firstMatch; if b.exists { b.tap(); print("PROBE run tapped \(label)"); break } }
            if app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "gamberi")).firstMatch.exists { break } }
        keep("\(name)-home", home); keep("\(name)-app", app)
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "gamberi")).firstMatch.exists)
    }
    @MainActor func test4Run() { run("run") }
    @MainActor func test5Again() { run("again") }
}

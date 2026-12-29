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
    @MainActor func test6Notifications() { share("Notifications from other apps", "Translate notifications", "notify") }
    @MainActor private func openLibrary() {
        shortcuts.terminate(); shortcuts.launch(); sleep(6)
        let back = shortcuts.buttons["BackButton"].firstMatch
        if back.exists, back.isHittable { back.tap(); sleep(6) }
    }
    /// Switches the automation on in the list of automations, and looks at what it asks.
    @MainActor func test7Switch() {
        openLibrary(); keep("switch-library", shortcuts)
        shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Automation")).firstMatch.tap()
        let on = shortcuts.switches.firstMatch
        XCTAssert(on.waitForExistence(timeout: 60)); print("PROBE switch \(on.label) = \(on.value ?? "") at \(on.frame)")
        on.coordinate(withNormalizedOffset: CGVector(dx: on.frame.width > 100 ? 0.84 : 0.5, dy: 0.5)).tap(); sleep(8); keep("switch-tapped", shortcuts)
        print("PROBE switch now \(on.value ?? "")"); answer("switch", ["Turn On", "Enable", "Continue", "Allow", "Done"]); sleep(4)
        print("PROBE switch at last \(on.value ?? "")"); keep("switch-after", shortcuts)
        XCTAssertEqual(on.value as? String, "1")
        shortcuts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "WhatsApp")).firstMatch.tap(); sleep(8); keep("switch-inside", shortcuts)
    }
    /// Makes one from nothing.
    @MainActor func test8ByHand() {
        openLibrary()
        shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Automation")).firstMatch.tap(); sleep(6)
        shortcuts.buttons.matching(NSPredicate(format: "label IN %@", ["Create Shortcut", "Add", "New Shortcut", "New Automation", "Create Automation", "plus"])).firstMatch.tap(); sleep(10)
        shortcuts.buttons.matching(NSPredicate(format: "label IN %@", ["Edit", "Editor"])).firstMatch.tap(); sleep(6)
        shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Automation")).firstMatch.tap(); sleep(6)
        let notification = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Notification")).firstMatch
        for _ in 0..<8 where !(notification.exists && notification.isHittable) { shortcuts.swipeUp(); sleep(2) }
        keep("hand-found", shortcuts); notification.tap(); sleep(8); keep("hand-chosen", shortcuts)
        let expand = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Expand")).firstMatch
        if expand.exists { expand.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(8); keep("hand-options", shortcuts) }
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

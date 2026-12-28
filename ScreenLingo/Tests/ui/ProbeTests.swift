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
        sleep(3); keep("\(name)-editor", shortcuts)
    }
    private let raw = "https%3A%2F%2Fraw.githubusercontent.com%2FLayaris%2FDMApps%2Fclaude%2Fprobe-shortcuts%2Fprobe%2Fsigned%2F"
    @MainActor func test0First() { shortcuts.launch(); sleep(5); answer("first", agree); sleep(2); answer("first", agree); keep("first", shortcuts) }
    @MainActor private func link(_ link: String, _ name: String) {
        shortcuts.terminate(); XCUIDevice.shared.system.open(URL(string: link)!)
        for step in 0..<3 { sleep(4); keep("\(name)-\(step)", shortcuts); answer(name, agree) }
        answer(name, ["OK"])
    }
    @MainActor func test1Links() {
        link("shortcuts://import-shortcut?url=\(raw)many.shortcut&name=many", "raw")
        link("shortcuts://import-shortcut?url=\(raw)none.shortcut&name=none&silent=true", "raw-none")
        link("shortcuts://import-workflow?url=http%3A%2F%2Flocalhost%3A8098%2Fmessages.shortcut&name=messages", "workflow")
        link("https://www.icloud.com/shortcuts/c4f1c28790194a3aa255600ad50ca8bf", "cloud")
    }
    @MainActor func test2File() {
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../probe/signed/messages.shortcut").standardized
        XCUIDevice.shared.system.open(file)
        for step in 0..<3 { sleep(4); keep("file-\(step)", shortcuts); answer("file", agree) }
        look("messages", "file-look")
    }
    @MainActor private func share(_ row: String, _ button: String, _ name: String) {
        addFromApp(row, button, name, steps: 0)
        let app = XCUIApplication(); sleep(3); keep("\(name)-sheet", app)
        let target = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Shortcuts")).firstMatch
        if target.waitForExistence(timeout: 5) { target.tap() } else { print("PROBE no Shortcuts in the sheet") }
        confirm(name)
        look(button, "\(name)-look")
    }
    @MainActor func test3Screen() {
        share("Action button", "Translate the whole screen", "screen")
        XCUIDevice.shared.system.open(URL(string: "http://localhost:8099/pages/diner")!); sleep(6)
        XCUIDevice.shared.system.open(URL(string: "shortcuts://run-shortcut?name=Translate%20the%20whole%20screen")!)
        for step in 0..<6 { sleep(3); keep("screen-run-\(step)", step == 5 ? XCUIApplication() : home); answer("run", agree) }
    }
    @MainActor func test4Notifications() { share("Notifications from other apps", "Translate notifications", "notify") }
    @MainActor func test5Screenshots() { share("Action button", "Translate every screenshot", "shots") }
    @MainActor func test7ActionButton() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences"); settings.terminate(); settings.launch(); sleep(2)
        keep("settings", settings)
        let row = settings.descendants(matching: .any)["Action Button"].firstMatch
        if row.exists { row.tap(); sleep(3); keep("action-button", settings) }
        XCUIDevice.shared.press(.home); sleep(1); XCUIDevice.shared.press(.action); sleep(2); keep("action-pressed", home); XCUIDevice.shared.press(.home); XCUIDevice.shared.press(.home)
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.005))
            .press(forDuration: 0.05, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
        sleep(2); home.buttons["Add Controls"].firstMatch.tap(); sleep(2); keep("control-edit", home)
        let more = home.buttons["Add a Control"].firstMatch
        if more.exists { more.tap(); sleep(3); keep("control-gallery", home) }
    }
}

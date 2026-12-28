import XCTest

final class ProbeTests: XCTestCase {
    @MainActor private func keep(_ name: String, _ app: XCUIApplication? = nil) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name; picture.lifetime = .keepAlways; add(picture)
        if let app { let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree) }
    }
    @MainActor private func importing(_ url: String, _ name: String) {
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        XCUIDevice.shared.system.open(URL(string: url)!)
        for step in 0..<4 {
            sleep(4)
            keep("\(name)-\(step)", shortcuts)
            for label in ["Continue", "Get Started", "Not Now", "Add Shortcut", "Open", "Allow"] {
                let button = shortcuts.buttons[label].firstMatch
                if button.exists, button.isHittable { button.tap(); print("PROBE \(name) tapped \(label)"); break }
            }
        }
        shortcuts.terminate()
    }
    @MainActor func test0Shortcuts() {
        let app = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        app.launch(); sleep(6); keep("shortcuts", app)
        for label in ["Continue", "Get Started", "Not Now"] { let b = app.buttons[label].firstMatch; if b.exists { b.tap(); sleep(2) } }
        keep("shortcuts-2", app)
    }
    @MainActor func test1Local() { importing("shortcuts://import-shortcut?url=http%3A%2F%2Flocalhost%3A8098%2Fsigned%2Fnotify-one.shortcut&name=Notifiche", "local-notify-one") }
    @MainActor func test2Screen() { importing("shortcuts://import-shortcut?url=http%3A%2F%2Flocalhost%3A8098%2Fsigned%2Fscreen.shortcut&name=Schermo", "local-screen") }
    @MainActor func test3Cloud() { importing("https://www.icloud.com/shortcuts/c4f1c28790194a3aa255600ad50ca8bf", "cloud") }
    @MainActor func test4Many() { importing("shortcuts://import-shortcut?url=http%3A%2F%2Flocalhost%3A8098%2Fsigned%2Fnotify-many.shortcut", "local-many") }
    @MainActor func test5None() { importing("shortcuts://import-shortcut?url=http%3A%2F%2Flocalhost%3A8098%2Fsigned%2Fnotify-none.shortcut", "local-none") }
    @MainActor func test6Plain() { importing("shortcuts://import-shortcut?url=http%3A%2F%2Flocalhost%3A8098%2Fplain%2Fscreen.shortcut", "plain-screen") }
}

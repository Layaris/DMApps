import Foundation

/// A shortcut that comes with the app. Shortcuts asks the user to confirm it and adds it whole,
/// with its automation, which iOS leaves switched off until the user turns it on.
/// `Design/shortcuts.py` describes what is in the files.
enum ReadyShortcut: String {
    case screen = "Screen"
    case panel = "Panel"
    case notifications = "Notifications"
    case screenshots = "Screenshots"

    var name: String {
        switch self {
        case .screen: String(localized: "Translate the whole screen")
        case .panel: String(localized: "Translate in a panel")
        case .notifications: String(localized: "Translate notifications")
        case .screenshots: String(localized: "Translate every screenshot")
        }
    }

    /// The files call the actions of ScreenLingo by its identifier. A tool that installs the app
    /// under another one leaves them without their actions, and only the way by hand remains.
    static let isAvailable = Bundle.main.bundleIdentifier == "app.screenlingo.ios"

    /// A copy named in the language of the app, since the shortcut takes the name of its file.
    func file() throws -> URL {
        guard let original = Bundle.main.url(forResource: rawValue, withExtension: "shortcut") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let copy = URL.temporaryDirectory.appending(path: name).appendingPathExtension("shortcut")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: original, to: copy)
        return copy
    }
}

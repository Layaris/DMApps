import ScreenLingoKit
import SafariServices
import SwiftUI

/// How to reach ScreenLingo from the rest of iPhone, with a way straight there where iOS has one.
struct ShortcutsGuide: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            if ReadyShortcut.isAvailable {
                Section {
                    AddShortcutButton(.screen)
                    AddShortcutButton(.panel)
                } header: {
                    Text("Translate any screen with one press")
                } footer: {
                    Text("Choose Shortcuts, then Add Shortcut. Both take a screenshot: the first shows it over the whole screen, with the translations where the texts stand; the second lists them in a panel, over the app you are using.")
                }
            } else {
                Section("Translate any screen with one press") {
                    GuideStep(1, "In the Shortcuts app, make a shortcut with Take Screenshot, followed by Translate a screenshot in place from ScreenLingo.")
                    OpenShortcutsButton()
                }
            }
            Section("Where to put the shortcut") {
                LabeledContent("Action button") { Text("Settings, Action Button, Shortcut") }
                LabeledContent("Control Center") { Text("Hold a free spot, Add a Control, Shortcut") }
                LabeledContent("Back Tap") { Text("Settings, Accessibility, Touch, Back Tap") }
            }
            if ReadyShortcut.isAvailable {
                Section {
                    AddShortcutButton(.screenshots)
                } header: {
                    Text("Every screenshot you take")
                } footer: {
                    Text("Translates each screenshot in a panel as soon as it is saved. After adding it, turn on its automation in Shortcuts.")
                }
            }
            Section {
                GuideStep(1, "Turn on ScreenLingo and allow it on all websites.")
                GuideStep(2, "On a page, tap the page menu next to the address, then ScreenLingo.")
                Button("Open the Safari settings") {
                    SFSafariSettings.openExtensionsSettings(forIdentifiers: ["app.screenlingo.ios.Safari"], completionHandler: nil)
                }
            } header: {
                Text("Pages in Safari")
            }
            Section {
                Text("Choose ScreenLingo as the translation app: Translate in the menu of a selected text then opens it in any app.")
                Button("Choose the default apps") {
                    if let url = URL(string: UIApplication.openDefaultApplicationsSettingsURLString) { openURL(url) }
                }
            } header: {
                Text("Selected text")
            }
            Section("Always close at hand") {
                Text("Add the ScreenLingo controls to Control Center, or its widgets to the Home and Lock Screen.")
            }
        }
        .navigationTitle("Other apps")
        .navigationBarTitleDisplayMode(.inline)
    }
}

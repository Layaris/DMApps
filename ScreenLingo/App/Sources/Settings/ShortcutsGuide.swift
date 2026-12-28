import AppIntents
import ScreenLingoKit
import SafariServices
import SwiftUI

/// How to reach ScreenLingo from the rest of iPhone, with a way straight there where iOS has one.
struct ShortcutsGuide: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                step(1, "In the Shortcuts app, make a shortcut with Take Screenshot, followed by Translate an image from ScreenLingo.")
                step(2, "In Settings, Action Button, choose Shortcut and pick it. For Back Tap, look in Accessibility, Touch.")
                ShortcutsLink().shortcutsLinkStyle(.automatic).listRowSeparator(.hidden)
            } header: {
                Text("Translate any screen with one press")
            } footer: {
                Text("The translation appears over the app you are using, without opening ScreenLingo.")
            }
            Section {
                step(1, "Turn on ScreenLingo and allow it on all websites.")
                step(2, "On a page, tap the page menu next to the address, then ScreenLingo.")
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

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(number, format: .number).font(.headline).monospacedDigit().accessibilityLabel("Step \(number)")
            Text(text)
        }
    }
}

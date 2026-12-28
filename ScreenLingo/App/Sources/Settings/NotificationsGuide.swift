import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// Sets up translated notifications: the permission here, the automation in Shortcuts.
struct NotificationsGuide: View {
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model
    @State private var isAllowed = false
    @State private var isSending = false
    @State private var failure: TranslationFailure?

    var body: some View {
        List {
            Section {
                if isAllowed {
                    Label("ScreenLingo may send notifications", systemImage: "checkmark")
                    Button("Send an example", action: sendExample).disabled(isSending)
                    if let failure { FailureRow(failure: failure) }
                } else {
                    Button("Allow notifications", action: allow)
                }
            } footer: {
                Text("The translation arrives as a notification of ScreenLingo, next to the original one.")
            }
            if ReadyShortcut.isAvailable {
                Section {
                    AddShortcutButton(.notifications)
                    GuideStep(1, "Confirm with Add Shortcut.")
                    GuideStep(2, "Open the new shortcut, tap WhatsApp in its first line and choose the apps to translate.")
                    GuideStep(3, "Turn on its automation: iOS lets only you do it.")
                } header: {
                    Text("The automation")
                } footer: {
                    limits
                }
                Section {
                    DisclosureGroup("Make it by hand") { byHand }
                }
            } else {
                Section { byHand } header: { Text("One automation for each app") } footer: { limits }
            }
        }
        .navigationTitle("Notifications from other apps")
        .navigationBarTitleDisplayMode(.inline)
        .task { isAllowed = await Notifications.isAllowed }
    }

    private var limits: Text {
        Text("iOS leaves out silenced chats, hidden previews and apps locked with Face ID. A message already in your language is not repeated.")
    }

    @ViewBuilder private var byHand: some View {
        GuideStep(1, "In the Shortcuts app open Automation, tap the plus and choose Notification.")
        GuideStep(2, "Choose the app, for example WhatsApp, and Run Immediately.")
        GuideStep(3, "Add the action Translate a notification from ScreenLingo.")
        GuideStep(4, "In Message put the text of the notification, in Title its title. In App write the name of the app.")
        OpenShortcutsButton()
    }

    private func allow() {
        Task {
            isAllowed = await Notifications.askPermission()
            // Once refused, only the Settings of the iPhone can change it.
            if !isAllowed, let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
        }
    }

    /// Goes the same way as a real one, so it also proves that the engine works.
    private func sendExample() {
        isSending = true
        failure = nil
        let isJapanese = model.preferences.target.base == "ja"
        Task {
            do {
                try await Notifications.translate(
                    isJapanese ? "See you at seven at the station, near the main entrance." : "7時に駅の正面入口で会いましょう。",
                    heading: isJapanese ? "Emma" : "Yuki", app: "LINE"
                )
            } catch let error as TranslationFailure {
                failure = error
            } catch {
                isAllowed = await Notifications.isAllowed
            }
            isSending = false
        }
    }
}

<<<<<<< HEAD
/// Adds a shortcut that comes with the app. Shortcuts opens and asks to confirm.
struct AddShortcutButton: View {
    private let shortcut: ReadyShortcut
    @State private var isAdding = false
    @State private var problem: String?
=======
/// Hands a shortcut that comes with the app over to Shortcuts, which only takes files from there.
struct AddShortcutButton: View {
    private let shortcut: ReadyShortcut
    @State private var file: URL?
>>>>>>> claude/glossa

    init(_ shortcut: ReadyShortcut) { self.shortcut = shortcut }

    var body: some View {
<<<<<<< HEAD
        Button("Add “\(shortcut.name)”", systemImage: "plus", action: add).disabled(isAdding)
        if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
    }

    private func add() {
        isAdding = true
        problem = nil
        Task {
            do { try await shortcut.add() } catch { problem = error.localizedDescription }
            isAdding = false
        }
=======
        ShareLink(item: file ?? .temporaryDirectory) { Label("Add “\(shortcut.name)”", systemImage: "plus") }
            .disabled(file == nil)
            .task { file = try? shortcut.file() }
>>>>>>> claude/glossa
    }
}

struct OpenShortcutsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button("Open Shortcuts") { if let url = URL(string: "shortcuts://") { openURL(url) } }
    }
}

struct GuideStep: View {
    private let number: Int
    private let text: LocalizedStringKey

    init(_ number: Int, _ text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(number, format: .number).font(.headline).monospacedDigit().accessibilityLabel("Step \(number)")
            Text(text)
        }
    }
}

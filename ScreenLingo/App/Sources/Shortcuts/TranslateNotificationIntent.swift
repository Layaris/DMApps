import AppIntents
import ScreenLingoCore
import ScreenLingoKit
import UserNotifications

/// Shows a notification of another app again, translated. The automation in Shortcuts that runs
/// when an app notifies hands the text over; iOS gives no app the notifications of the others.
struct TranslateNotificationIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate a notification"
    static let description = IntentDescription(
        "Shows the notification of another app again, translated. Use it in an automation that runs when the app notifies."
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Message", inputOptions: String.IntentInputOptions(multiline: true))
    var message: String

    @Parameter(title: "Title")
    var heading: String?

    @Parameter(title: "App", description: "Shown above the translation, to tell the apps apart.")
    var app: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Translate the notification \(\.$message)") {
            \.$heading
            \.$app
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try await Notifications.translate(message, heading: heading, app: app))
    }

    enum Problem: Error, CustomLocalizedStringResourceConvertible {
        case notAllowed
        var localizedStringResource: LocalizedStringResource { "Allow notifications for ScreenLingo in the Settings of the iPhone." }
    }
}

enum Notifications {
    /// Translates the text of a notification and shows it. Returns the text as it is when there is
    /// nothing to translate.
    @discardableResult
    static func translate(_ message: String, heading: String?, app: String?) async throws -> String {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        // A photo or a sticker arrives without words.
        guard !ScriptProfile(text).hasNoLetters else { return message }
        guard await isAllowed else { throw TranslateNotificationIntent.Problem.notAllowed }

        let preferences = TranslationCenter.storedPreferences()
        let language = LanguageDetector.system.language(of: text)
        guard language?.base != preferences.target.base else { return message }

        let center = TranslationCenter(preferences: preferences)
        await center.start()
        // The title is mostly the name of who writes, so it stays as it is.
        let request = preferences.request([Segment(id: 0, text: text)], kind: .message)
        let translation = try await center.translator.translate(request)[0] ?? text
        try await show(translation, of: text, heading: heading, app: app)
        await center.cache.save()
        return translation
    }

    private nonisolated static let originalKey = "original"

    static var isAllowed: Bool {
        get async {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            return [.authorized, .provisional, .ephemeral].contains(status)
        }
    }

    /// Asks once; afterwards iOS answers with what was decided then.
    static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    private static func show(_ translation: String, of original: String, heading: String?, app: String?) async throws {
        let content = UNMutableNotificationContent()
        let names = [app, heading].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        content.title = names.first ?? String(localized: "Translation")
        if names.count > 1 { content.subtitle = names[1] }
        content.body = translation
        content.sound = .default
        // One stack for each conversation, as the app itself does.
        content.threadIdentifier = names.joined(separator: "|")
        content.userInfo = [originalKey: original]
        try await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    nonisolated static func original(in response: UNNotificationResponse) -> String? {
        response.notification.request.content.userInfo[originalKey] as? String
    }
}

/// Opens the text of a translated notification, with its original, when it is tapped.
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: @MainActor @Sendable (String) -> Void = { _ in }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let original = Notifications.original(in: response) else { return }
        await onOpen(original)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }
}

import AppIntents
import ScreenLingoKit

/// Opens the app and starts something. The widgets, the controls and the shortcuts share these;
/// the app finds the request in the common folder as it comes to the front.
struct StartScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Translate the screen"
    static let description = IntentDescription("Opens ScreenLingo and starts translating the screen in a floating window.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        try SharedInbox.put(.action(.startScreen))
        return .result()
    }
}

struct StartCaptionsIntent: AppIntent {
    static let title: LocalizedStringResource = "Start translated captions"
    static let description = IntentDescription("Opens ScreenLingo and turns speech around you into translated captions.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        try SharedInbox.put(.action(.startCaptions))
        return .result()
    }
}

struct TakePhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Photograph and translate"
    static let description = IntentDescription("Opens the camera of ScreenLingo to translate a sign, a page or a menu.")
    static let supportedModes: IntentModes = .foreground

    func perform() async throws -> some IntentResult {
        try SharedInbox.put(.action(.takePhoto))
        return .result()
    }
}

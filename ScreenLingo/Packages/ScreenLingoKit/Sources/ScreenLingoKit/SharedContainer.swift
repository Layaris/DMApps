import Foundation
import ScreenLingoCore

/// Where the app and its extensions keep what they share.
///
/// Tools that sign the app with a personal Apple account rename the app group and the keychain
/// group, so the real names are read from the provisioning profile instead of being assumed.
public enum SharedContainer {
    public static let declaredGroup = "group.app.screenlingo.ios"

    public static let groupIdentifier: String? = {
        let candidates = [declaredGroup] + profileValues("com.apple.security.application-groups")
        return candidates.first {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil
        }
    }()

    /// The keychain group shared with the extensions, when the signature has one.
    public static let keychainGroup: String? = {
        let groups = profileValues("keychain-access-groups")
        // A profile grants "TEAM.*"; the app asks for "TEAM.app.screenlingo.shared" within it.
        guard let team = groups.first?.split(separator: ".").first else { return nil }
        return "\(team).app.screenlingo.shared"
    }()

    public static let folder: URL = {
        let base = groupIdentifier.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        } ?? URL.applicationSupportDirectory
        return base.appending(path: "ScreenLingo", directoryHint: .isDirectory)
    }()

    public static var defaults: UserDefaults {
        groupIdentifier.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private static func profileValues(_ key: String) -> [String] {
        // An extension sits in PlugIns/ inside the app, and carries a profile of its own.
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
              let profile = try? PropertyListSerialization.propertyList(
                  from: data[start.lowerBound..<end.upperBound], format: nil
              ) as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements[key] as? [String] ?? []
    }
}

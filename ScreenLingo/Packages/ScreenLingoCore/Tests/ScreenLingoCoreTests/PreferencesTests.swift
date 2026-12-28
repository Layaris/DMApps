import Foundation
import Testing
@testable import ScreenLingoCore

@Suite struct PreferencesTests {
    @Test func survivesOldAndDamagedFiles() throws {
        var preferences = Preferences(target: .italian)
        preferences.live.scope = .fixedArea
        preferences.source = .japanese
        #expect(Preferences.decode(try JSONEncoder().encode(preferences), defaults: Preferences()) == preferences)

        let old = Data(#"{"target":"it","live":{"scope":"clipboard"},"gone":1}"#.utf8)
        let read = Preferences.decode(old, defaults: Preferences())
        #expect(read.target == .italian && read.live.scope == .clipboard && read.live.showsOriginal)

        let damaged = Data(#"{"target":"it","engine":"telepathy","tone":"formal"}"#.utf8)
        let repaired = Preferences.decode(damaged, defaults: Preferences())
        #expect(repaired.target == .italian && repaired.tone == .formal && repaired.engine == .onDevice)
        #expect(Preferences.decode(Data("x".utf8), defaults: preferences) == preferences)
    }
}

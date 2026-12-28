import ActivityKit
import Foundation

/// The captions on the lock screen and in the Dynamic Island.
public struct CaptionsActivity: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var text: String
        public var source: String
        public var isPaused: Bool

        public init(text: String, source: String, isPaused: Bool) {
            // An update larger than 4 KB is refused by the system.
            self.text = String(text.suffix(400))
            self.source = String(source.suffix(200))
            self.isPaused = isPaused
        }
    }

    public var startDate: Date
    public var languages: String

    public init(startDate: Date, languages: String) {
        self.startDate = startDate
        self.languages = languages
    }
}

import Foundation

/// Decides who spoke when two recognisers, one for each language of a conversation, listen to the
/// same audio. The one listening in the wrong language still reports words, only unlikely ones.
public struct ConversationArbiter: Sendable {
    public struct Hearing: Sendable, Equatable {
        /// 0 or 1, for the two languages.
        public var side: Int
        public var text: String
        public var start: TimeInterval
        public var end: TimeInterval
        public var isFinal: Bool
        /// From 0 to 1, as the recogniser gives it.
        public var confidence: Double

        public init(side: Int, text: String, start: TimeInterval, end: TimeInterval, isFinal: Bool, confidence: Double) {
            self.side = side
            self.text = text
            self.start = start
            self.end = end
            self.isFinal = isFinal
            self.confidence = confidence
        }

        func overlaps(_ other: Hearing) -> Bool {
            let shared = min(end, other.end) - max(start, other.start)
            return shared > 0.35 * min(end - start, other.end - other.start)
        }
    }

    /// Seconds of audio to wait for the other recogniser before taking a sentence as it is.
    public var patience: TimeInterval = 2.5
    /// Set to listen to one language only.
    public var lockedSide: Int?

    private let languages: [Language]
    private let detector: LanguageDetector
    private var waiting: [Hearing] = []
    private var current: [Hearing?] = [nil, nil]

    public init(languages: [Language], detector: LanguageDetector) {
        self.languages = languages
        self.detector = detector
    }

    /// What is probably being said right now.
    public var provisional: Hearing? {
        let candidates = current.compactMap(\.self).filter { lockedSide == nil || $0.side == lockedSide }
        return candidates.max { score($0) < score($1) }
    }

    /// Takes a report and returns the sentences that are now certain, in the order they were said.
    public mutating func add(_ hearing: Hearing) -> [Hearing] {
        if let lockedSide, hearing.side != lockedSide { return [] }
        let hasText = !hearing.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hearing.isFinal else {
            current[hearing.side] = hasText ? hearing : nil
            return settle(at: hearing.end)
        }
        current[hearing.side] = nil
        if hasText { waiting.append(hearing) }
        return settle(at: hearing.end)
    }

    /// Takes everything still waiting, at the end of the audio.
    public mutating func finish() -> [Hearing] {
        current = [nil, nil]
        return settle(at: .infinity)
    }

    private mutating func settle(at time: TimeInterval) -> [Hearing] {
        var certain: [Hearing] = []
        waiting.sort { $0.start < $1.start }
        while let first = waiting.first {
            let rivals = waiting.filter { $0.side != first.side && $0.overlaps(first) }
            // Either side may still be busy with the rest of the same stretch.
            let isOpen = (current[1 - first.side].map { $0.overlaps(first) } ?? false)
                || (current[first.side].map { own in rivals.contains { $0.overlaps(own) } } ?? false)
            // A recogniser that hears nothing reports nothing, so silence cannot be told from delay.
            guard lockedSide != nil || (!rivals.isEmpty && !isOpen) || time - first.end >= patience else { break }
            // One side may cut in two what the other took as a whole: weigh all of it together.
            let own = waiting.filter { hearing in
                hearing.side == first.side && (hearing == first || rivals.contains { $0.overlaps(hearing) })
            }
            let winners = rivals.isEmpty || average(own) >= average(rivals) ? own : rivals
            certain += winners
            waiting.removeAll { own.contains($0) || rivals.contains($0) }
        }
        return certain.sorted { $0.start < $1.start }
    }

    private func average(_ hearings: [Hearing]) -> Double {
        let weight = hearings.reduce(0) { $0 + Double($1.text.count) }
        return weight == 0 ? 0 : hearings.reduce(0) { $0 + score($1) * Double($1.text.count) } / weight
    }

    private func score(_ hearing: Hearing) -> Double {
        guard hearing.text.count >= 6,
              let language = detector.language(of: hearing.text, hints: languages) else { return hearing.confidence }
        return hearing.confidence + (language.matches(languages[hearing.side]) ? 0.12 : -0.2)
    }
}

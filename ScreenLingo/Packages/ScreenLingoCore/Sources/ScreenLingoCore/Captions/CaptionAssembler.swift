import Foundation

/// Builds caption lines out of what a speech recogniser reports: provisional guesses that keep
/// changing, then a final version of the same stretch of audio.
public struct CaptionAssembler: Sendable {
    /// A line longer than this is cut at the next pause between sentences.
    public var preferredLength = 90
    /// Silence that starts a new line.
    public var pause: TimeInterval = 1.6

    public private(set) var lines: [TranscriptLine] = []
    /// What is being said right now; it may still change.
    public private(set) var provisional: TranscriptLine?

    public init() {}

    /// Returns the lines that were completed by this result.
    @discardableResult
    public mutating func add(
        _ text: String, start: TimeInterval, end: TimeInterval, isFinal: Bool,
        language: Language? = nil, speaker: Int? = nil
    ) -> [TranscriptLine] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isFinal else {
            provisional = text.isEmpty ? nil : TranscriptLine(
                id: provisional?.id ?? UUID(), start: start, end: end, text: text, language: language,
                speaker: speaker
            )
            return []
        }
        // The final version takes over the identity of its draft, so the view does not jump.
        let id = provisional?.id
        provisional = nil
        guard !text.isEmpty else { return [] }

        let sentences = SentenceSplitter.split(text, preferredLength: preferredLength)
        let total = max(1, sentences.reduce(0) { $0 + $1.count })
        var clock = start
        var completed: [TranscriptLine] = []
        for (index, sentence) in sentences.enumerated() {
            let share = (end - start) * Double(sentence.count) / Double(total)
            completed.append(TranscriptLine(
                id: index == 0 ? id ?? UUID() : UUID(), start: clock, end: clock + share, text: sentence,
                language: language, speaker: speaker
            ))
            clock += share
        }
        lines += completed
        return completed
    }

    public mutating func setTranslation(_ text: String, for id: UUID) {
        if provisional?.id == id { provisional?.translation = text }
        if let index = lines.lastIndex(where: { $0.id == id }) { lines[index].translation = text }
    }

    public mutating func toggleStar(_ id: UUID) {
        if let index = lines.lastIndex(where: { $0.id == id }) { lines[index].isStarred.toggle() }
    }

    public mutating func setSpeaker(_ speaker: Int, for id: UUID) {
        if let index = lines.lastIndex(where: { $0.id == id }) { lines[index].speaker = speaker }
    }
}

public enum SentenceSplitter {
    private static let ends: Set<Character> = [".", "!", "?", "。", "！", "？", "…", "؟", "।"]
    private static let closers: Set<Character> = ["\"", "'", "”", "’", "」", "』", ")", "）"]

    /// Cuts a text into sentences and joins short ones up to the preferred length.
    public static func split(_ text: String, preferredLength: Int = 90) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            current.append(character)
            index += 1
            guard ends.contains(character) else { continue }
            while index < characters.count, closers.contains(characters[index]) || ends.contains(characters[index]) {
                current.append(characters[index])
                index += 1
            }
            // "3.5" and "e.g. this" are not ends; an ideographic full stop always is.
            let isWide = !character.isASCII && character != "…"
            if isWide || index >= characters.count || characters[index].isWhitespace && current.count > 5 {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }

        return sentences.reduce(into: [String]()) { lines, sentence in
            guard let last = lines.last, last.count + sentence.count < preferredLength else {
                lines.append(sentence)
                return
            }
            lines[lines.count - 1] = LineJoiner.join([last, sentence])
        }
    }
}

/// Tells voices apart by pitch and timbre, well enough for two or three people in a room.
/// Each line is described by a short vector; close vectors are the same person.
public struct SpeakerSorter: Sendable {
    public var tolerance: Double
    public var maximum: Int
    private var voices: [(center: [Double], weight: Double)] = []

    public init(tolerance: Double = 1.1, maximum: Int = 6) {
        self.tolerance = tolerance
        self.maximum = maximum
    }

    /// Returns the number of the speaker, starting from 1.
    public mutating func speaker(for features: [Double]) -> Int {
        let distances = voices.map { voice in
            zip(voice.center, features).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
        }
        if let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }),
           distances[nearest] < tolerance || voices.count >= maximum {
            let weight = min(voices[nearest].weight, 20)
            voices[nearest].center = zip(voices[nearest].center, features).map {
                ($0 * weight + $1) / (weight + 1)
            }
            voices[nearest].weight += 1
            return nearest + 1
        }
        voices.append((features, 1))
        return voices.count
    }
}

/// Measures a voice: the pitch by autocorrelation, the timbre by the energy in a few bands.
public enum VoiceFeatures {
    /// Returns `nil` when there is not enough voiced sound to tell.
    public static func measure(_ samples: [Float], sampleRate: Double) -> [Double]? {
        let frame = Int(sampleRate * 0.04)
        guard samples.count >= frame * 5 else { return nil }
        var pitches: [Double] = []
        var brightness: [Double] = []
        for start in stride(from: 0, to: samples.count - frame, by: frame) {
            let part = samples[start..<(start + frame)]
            let energy = part.reduce(0) { $0 + $1 * $1 } / Float(frame)
            guard energy > 1e-5, let pitch = pitch(of: Array(part), sampleRate) else { continue }
            pitches.append(log2(pitch / 100) * 2)
            var crossings = 0
            var last = part.first ?? 0
            for sample in part.dropFirst() {
                if (sample >= 0) != (last >= 0) { crossings += 1 }
                last = sample
            }
            brightness.append(log2(Double(crossings) / 0.04 / 1000 + 0.05))
        }
        guard pitches.count >= 4 else { return nil }
        return [median(pitches), median(brightness) * 0.5]
    }

    private static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    private static func pitch(of samples: [Float], _ sampleRate: Double) -> Double? {
        let shortest = Int(sampleRate / 380), longest = min(samples.count / 2, Int(sampleRate / 75))
        guard shortest < longest else { return nil }
        let window = samples.count - longest
        var best: (lag: Int, score: Float) = (0, 0)
        var energy: Float = 0
        for index in 0..<window { energy += samples[index] * samples[index] }
        guard energy > 0 else { return nil }
        for lag in shortest...longest {
            var sum: Float = 0, other: Float = 0
            for index in 0..<window {
                sum += samples[index] * samples[index + lag]
                other += samples[index + lag] * samples[index + lag]
            }
            let score = sum / (energy * other).squareRoot()
            if score > best.score { best = (lag, score) }
        }
        return best.score > 0.6 ? sampleRate / Double(best.lag) : nil
    }
}

import Foundation

/// The state of a live translation: which texts are on screen, what they say in the reader's
/// language, and which are still on their way.
public struct LiveBoard: Sendable {
    public struct Item: Sendable, Equatable, Identifiable {
        public let id: Int
        public var source: TextBlock
        public var translation: String?
        public var stage: TranslationStage?
    }

    public private(set) var items: [Item] = []
    /// Translations by source text; a text that scrolls away and back is there at once.
    private var known: [String: (text: String, stage: TranslationStage)] = [:]
    private var pending: Set<String> = []
    /// Texts that came back without a final version, and when to ask for them again. The wait
    /// doubles each time, so a text an engine cannot handle does not cost a request per frame.
    private var retries: [String: (count: Int, time: TimeInterval)] = [:]

    public init() {}

    /// Takes the texts now on screen and returns the ones to send for translation.
    public mutating func show(_ blocks: [TrackedBlock], at time: TimeInterval) -> [Segment] {
        items = blocks.map { tracked in
            let answer = known[tracked.block.text]
            return Item(
                id: tracked.id, source: tracked.block, translation: answer?.text, stage: answer?.stage
            )
        }
        var segments: [Segment] = []
        for item in items where item.stage != .final && !pending.contains(item.source.text) {
            let isWaiting = retries[item.source.text].map { $0.time > time } ?? false
            guard !isWaiting, !segments.contains(where: { $0.text == item.source.text }) else { continue }
            segments.append(Segment(id: item.id, text: item.source.text))
        }
        pending.formUnion(segments.map(\.text))
        return segments
    }

    public mutating func receive(_ texts: [Int: String], _ stage: TranslationStage, for segments: [Segment]) {
        for segment in segments {
            guard let text = texts[segment.id] else { continue }
            if let old = known[segment.text], old.stage > stage { continue }
            known[segment.text] = (text, stage)
        }
        for index in items.indices {
            guard let answer = known[items[index].source.text] else { continue }
            items[index].translation = answer.text
            items[index].stage = answer.stage
        }
        if known.count > 4000 {
            let visible = Set(items.map(\.source.text))
            known = known.filter { visible.contains($0.key) }
            retries = retries.filter { visible.contains($0.key) }
        }
    }

    /// Marks a request as over. Texts it left without a final version are asked for again later.
    public mutating func finish(_ segments: [Segment], at time: TimeInterval) {
        pending.subtract(segments.map(\.text))
        for text in segments.map(\.text) {
            if known[text]?.stage == .final {
                retries[text] = nil
            } else {
                let count = (retries[text]?.count ?? 0) + 1
                retries[text] = (count, time + min(30, pow(2, Double(count - 1))))
            }
        }
    }

    /// Forgets everything, for a change of language or engine.
    public mutating func reset() {
        self = LiveBoard()
    }

    /// Pairs shown last, to give the engine some context.
    public func recentPairs(_ count: Int = 6) -> [TranslatedPair] {
        items.suffix(count).compactMap { item in
            guard item.stage == .final, let text = item.translation else { return nil }
            return TranslatedPair(source: item.source.text, target: text)
        }
    }
}

import Foundation

/// A block of text followed from frame to frame.
public struct TrackedBlock: Sendable, Identifiable, Equatable {
    /// Stays the same while the text is on screen, wherever it moves.
    public let id: Int
    public var block: TextBlock
    /// Frames in a row in which the text was read the same way.
    public var sightings: Int
    public var misses: Int
}

/// Turns a flickering series of readings into steady text. Recognisers read the same label
/// slightly differently on each frame; without this, every wobble would be translated again.
public struct BlockTracker: Sendable {
    /// Readings at least this similar are the same text.
    public var similarity = 0.82
    /// Frames a text may go unread before it is dropped.
    public var patience = 1

    private var tracked: [TrackedBlock] = []
    private var nextID = 1

    public init() {}

    public var blocks: [TrackedBlock] { tracked.filter { $0.misses == 0 } }

    public mutating func reset() {
        tracked = []
    }

    /// Takes the blocks of a new frame, in reading order, and returns them with stable identities.
    @discardableResult
    public mutating func update(with blocks: [TextBlock]) -> [TrackedBlock] {
        var remaining = Array(tracked.indices)
        var result: [TrackedBlock] = []
        let prints = tracked.map { TextSimilarity.fingerprint($0.block.text) }

        for block in blocks {
            let print = TextSimilarity.fingerprint(block.text)
            var best: (index: Int, score: Double)?
            for index in remaining {
                // Captions and messages grow as they are written: they are the same text, longer.
                let isGrowing = prints[index].count >= 6 && print.hasPrefix(prints[index])
                let ratio = isGrowing ? 1 : TextSimilarity.ratio(print, prints[index])
                guard ratio >= threshold(for: print) else { continue }
                let score = ratio - 0.15 * displacement(tracked[index].block, block)
                if best.map({ score > $0.score }) ?? true { best = (index, score) }
            }
            guard let best else {
                result.append(TrackedBlock(id: nextID, block: block, sightings: 1, misses: 0))
                nextID += 1
                continue
            }
            remaining.removeAll { $0 == best.index }
            result.append(merge(tracked[best.index], with: block, print: print, old: prints[best.index]))
        }
        for index in remaining where tracked[index].misses < patience {
            var lost = tracked[index]
            lost.misses += 1
            lost.sightings = 0
            result.append(lost)
        }
        tracked = result
        return self.blocks
    }

    /// Short labels differ by one letter and mean something else: they have to match exactly.
    private func threshold(for print: String) -> Double {
        print.count <= 5 ? 1 : similarity
    }

    private func displacement(_ a: TextBlock, _ b: TextBlock) -> Double {
        let distance = hypot(a.frame.midX - b.frame.midX, a.frame.midY - b.frame.midY)
        return min(1, Double(distance / max(1, a.glyphSize * 20)))
    }

    private func merge(
        _ old: TrackedBlock, with block: TextBlock, print: String, old oldPrint: String
    ) -> TrackedBlock {
        var merged = old
        merged.misses = 0
        merged.sightings += 1
        // Where the text is comes from the new frame. What it says stays, unless the new reading is
        // clearly better: more confident, or longer because the text is still being typed out.
        let isGrowing = print.count > oldPrint.count && print.hasPrefix(oldPrint)
        let isBetter = print != oldPrint && block.confidence > old.block.confidence + 0.05
        let text = isGrowing || isBetter ? block.text : old.block.text
        if text != old.block.text { merged.sightings = 1 }
        merged.block = block
        merged.block.text = text
        merged.block.confidence = max(old.block.confidence, block.confidence)
        return merged
    }
}

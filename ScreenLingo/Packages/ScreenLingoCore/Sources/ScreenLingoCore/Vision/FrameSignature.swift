#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// A coarse brightness map of a frame, cheap enough to compute for every one of them.
public struct FrameSignature: Sendable, Equatable {
    public let columns: Int
    public let rows: Int
    /// Mean brightness and local contrast of each cell. Text that changes without changing the
    /// brightness of its cell still moves the contrast.
    private let brightness: [UInt8]
    private let contrast: [UInt8]

    public init(_ image: PixelView, columns: Int = 24, rows: Int = 52) {
        self.columns = columns
        self.rows = rows
        var brightness = [UInt8](repeating: 0, count: columns * rows)
        var contrast = brightness
        let stepX = max(1, image.width / columns / 8)
        let stepY = max(1, image.height / rows / 6)
        for row in 0..<rows {
            let top = row * image.height / rows, bottom = max(top + 1, (row + 1) * image.height / rows)
            for column in 0..<columns {
                let left = column * image.width / columns
                let right = max(left + 1, (column + 1) * image.width / columns)
                var sum = 0, count = 0, edges = 0
                for y in stride(from: top, to: min(bottom, image.height), by: stepY) {
                    var last: Int?
                    for x in stride(from: left, to: min(right, image.width), by: stepX) {
                        let luma = Int(image[x, y].luma)
                        sum += luma
                        count += 1
                        if let last { edges += abs(luma - last) }
                        last = luma
                    }
                }
                let index = row * columns + column
                brightness[index] = UInt8(sum / max(1, count))
                contrast[index] = UInt8(min(255, edges / max(1, count)))
            }
        }
        self.brightness = brightness
        self.contrast = contrast
    }

    /// The share of cells that differ, leaving out the ones under `mask` (in unit coordinates).
    /// ScreenLingo's own window is masked: a new translation in it is not a change on the screen.
    public func change(from other: FrameSignature, masking mask: CGRect? = nil) -> Double {
        guard columns == other.columns, rows == other.rows else { return 1 }
        var changed = 0, total = 0
        for row in 0..<rows {
            for column in 0..<columns {
                if let mask, mask.intersects(cell(column, row)) { continue }
                let index = row * columns + column
                total += 1
                let brightnessDelta = abs(Int(brightness[index]) - Int(other.brightness[index]))
                let contrastDelta = abs(Int(contrast[index]) - Int(other.contrast[index]))
                if brightnessDelta > 10 || contrastDelta > 7 { changed += 1 }
            }
        }
        return total == 0 ? 0 : Double(changed) / Double(total)
    }

    private func cell(_ column: Int, _ row: Int) -> CGRect {
        CGRect(
            x: Double(column) / Double(columns), y: Double(row) / Double(rows),
            width: 1 / Double(columns), height: 1 / Double(rows)
        )
    }
}

/// Decides which frames are worth reading. Reading every frame of a scroll wastes the battery and
/// produces half-drawn text, so the gate waits for the screen to settle, but never for long.
public struct ChangeGate: Sendable {
    public struct Tuning: Sendable {
        /// Share of cells that must move for the screen to count as changed.
        public var threshold = 0.004
        /// How long the screen has to stay still before it is read.
        public var settleTime: TimeInterval = 0.12
        /// Longest wait on a screen that never settles, such as a video.
        public var patience: TimeInterval = 0.7
        /// Even a still screen is read again now and then, in case a small change was missed.
        public var refreshInterval: TimeInterval = 6

        public init() {}
    }

    public var tuning: Tuning
    private var read: (signature: FrameSignature, time: TimeInterval)?
    private var previous: FrameSignature?
    private var lastMovement: TimeInterval = -.infinity
    private var pendingSince: TimeInterval?

    public init(tuning: Tuning = Tuning()) {
        self.tuning = tuning
    }

    public private(set) var isMoving = false

    /// Forgets what was read, so the next still frame is read whatever it shows.
    public mutating func reset() {
        self = ChangeGate(tuning: tuning)
    }

    public mutating func shouldRead(
        _ signature: FrameSignature, at time: TimeInterval, masking mask: CGRect? = nil
    ) -> Bool {
        defer { previous = signature }
        if let previous {
            isMoving = signature.change(from: previous, masking: mask) > tuning.threshold
            if isMoving { lastMovement = time }
        }
        guard let read else { return accept(signature, at: time) }

        guard signature.change(from: read.signature, masking: mask) > tuning.threshold else {
            pendingSince = nil
            return time - read.time > tuning.refreshInterval ? accept(signature, at: time) : false
        }
        let waitingSince = pendingSince ?? time
        pendingSince = waitingSince
        let hasSettled = !isMoving && time - lastMovement >= tuning.settleTime
        return hasSettled || time - waitingSince >= tuning.patience ? accept(signature, at: time) : false
    }

    private mutating func accept(_ signature: FrameSignature, at time: TimeInterval) -> Bool {
        read = (signature, time)
        pendingSince = nil
        return true
    }
}

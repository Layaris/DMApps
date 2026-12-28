@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ScreenLingoCore
import Synchronization

/// Brings audio from any source into the format the recognisers want, hands it to them, records
/// it, and remembers the last half minute to tell the voices apart.
nonisolated final class AudioPipeline: @unchecked Sendable {
    // Everything below is touched on this queue only.
    private let queue = DispatchQueue(label: "app.screenlingo.audio", qos: .userInitiated)
    private let format: AVAudioFormat
    private let listeners: [SpeechListener]
    private var converter: (from: AVAudioFormat, converter: AVAudioConverter)?
    private var recording: AVAudioFile?
    private var samples: [Float] = []
    private var isMuted = false

    private struct Meter { var seconds = 0.0; var level: Float = 0 }
    private let meter = Mutex(Meter())

    /// Seconds of audio taken in so far. It is the clock of the transcript.
    var time: TimeInterval { meter.withLock { $0.seconds } }
    /// Loudness from 0 to 1, for the level on screen.
    var level: Float { meter.withLock { $0.level } }

    init(format: AVAudioFormat, listeners: [SpeechListener], recording: URL?) throws {
        self.format = format
        self.listeners = listeners
        if let recording {
            try FileManager.default.createDirectory(
                at: recording.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            self.recording = try AVAudioFile(
                forWriting: recording,
                settings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: 32_000 * Int(format.channelCount),
                ],
                commonFormat: format.commonFormat, interleaved: format.isInterleaved
            )
        }
    }

    /// While ScreenLingo speaks, what the microphone hears is ScreenLingo. Silence keeps the clock running.
    func setMuted(_ muted: Bool) { queue.async { self.isMuted = muted } }

    func take(_ buffer: AVAudioPCMBuffer) {
        queue.async { self.process(buffer) }
    }

    func take(_ sample: CMSampleBuffer) {
        guard let description = sample.formatDescription, let format = AVAudioFormat(cmAudioFormatDescription: description) as AVAudioFormat?,
              sample.numSamples > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples))
        else { return }
        buffer.frameLength = buffer.frameCapacity
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(sample.numSamples), into: buffer.mutableAudioBufferList
        )
        if status == noErr { take(buffer) }
    }

    /// Waits until everything taken in so far has been processed.
    func drain() async {
        await withCheckedContinuation { continuation in queue.async { continuation.resume() } }
    }

    func finish() async {
        await withCheckedContinuation { continuation in
            queue.async {
                // The file is completed when the last reference to it goes.
                self.recording = nil
                continuation.resume()
            }
        }
    }

    /// Describes the voice heard between two moments, if they are recent enough.
    func voice(from start: TimeInterval, to end: TimeInterval) async -> [Double]? {
        let rate = format.sampleRate
        return await withCheckedContinuation { continuation in
            queue.async {
                let newest = self.time
                let first = self.samples.count - Int((newest - start) * rate)
                let last = min(self.samples.count, self.samples.count - Int((newest - end) * rate))
                guard first >= 0, last > first else { return continuation.resume(returning: nil) }
                // Five seconds are plenty, and more would only take longer.
                let part = Array(self.samples[first..<min(last, first + Int(rate * 5))])
                continuation.resume(returning: VoiceFeatures.measure(part, sampleRate: rate))
            }
        }
    }

    // MARK: On the queue

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let converted = convert(buffer), converted.frameLength > 0 else { return }
        if isMuted { silence(converted) }
        for listener in listeners {
            // The recognisers read at their own pace, each needs its own copy.
            if let copy = listeners.count > 1 ? converted.copy() as? AVAudioPCMBuffer : converted { listener.feed(copy) }
        }
        try? recording?.write(from: converted)
        remember(converted)
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.from != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format).map { (buffer.format, $0) }
            converter?.converter.primeMethod = .none
        }
        guard let converter = converter?.converter else { return nil }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        // The converter asks for its input before this call returns, on this same thread.
        nonisolated(unsafe) var input: AVAudioPCMBuffer? = buffer
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            defer { input = nil }
            status.pointee = input == nil ? .noDataNow : .haveData
            return input
        }
        return error == nil ? output : nil
    }

    private func silence(_ buffer: AVAudioPCMBuffer) {
        for part in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) }
        }
    }

    private func remember(_ buffer: AVAudioPCMBuffer) {
        let count = Int(buffer.frameLength), stride = buffer.stride
        var new = [Float](repeating: 0, count: count)
        if let data = buffer.floatChannelData {
            for index in 0..<count { new[index] = data[0][index * stride] }
        } else if let data = buffer.int16ChannelData {
            for index in 0..<count { new[index] = Float(data[0][index * stride]) / 32_768 }
        }
        samples += new
        let limit = Int(format.sampleRate * 30)
        // Trimmed in large steps: moving the whole array for every buffer would be wasteful.
        if samples.count > limit * 2 { samples.removeFirst(samples.count - limit) }

        let power = new.reduce(0) { $0 + $1 * $1 } / Float(max(1, count))
        let decibels = 10 * log10(max(power, 1e-9))
        meter.withLock {
            $0.seconds += Double(count) / format.sampleRate
            $0.level = max(min(1, (decibels + 55) / 45), $0.level * 0.8)
        }
    }
}

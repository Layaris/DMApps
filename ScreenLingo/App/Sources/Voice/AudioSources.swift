@preconcurrency import AVFoundation
import Foundation

/// The microphone of the iPhone or of the headphones.
final class Microphone {
    private let engine = AVAudioEngine()
    private var observer: (any NSObjectProtocol)?
    private var pipeline: AudioPipeline?
    private var cancelsEcho = false

    /// - Parameters:
    ///   - input: the microphone to use, if it is connected.
    ///   - cancelsEcho: takes the iPhone's own voice out of what it hears, for conversations read
    ///     aloud through the loudspeaker.
    func start(into pipeline: AudioPipeline, input: String?, cancelsEcho: Bool) throws {
        self.pipeline = pipeline
        self.cancelsEcho = cancelsEcho
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(
            .playAndRecord, mode: cancelsEcho ? .voiceChat : .default,
            options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
        )
        try audio.setActive(true)
        if let port = audio.availableInputs?.first(where: { $0.uid == input }) { try? audio.setPreferredInput(port) }
        try run()
        // Plugging in headphones stops the engine and may change the format.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { try? self?.run() }
        }
    }

    /// The microphones connected now. iOS lists them only to an app that is set up to record.
    static var inputs: [AVAudioSessionPortDescription] {
        let audio = AVAudioSession.sharedInstance()
        if audio.category != .playAndRecord {
            try? audio.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP])
        }
        return audio.availableInputs ?? []
    }

    func pause() { engine.pause() }

    func resume() throws { try engine.start() }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        pipeline = nil
    }

    private func run() throws {
        guard let pipeline else { return }
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        if cancelsEcho, !input.isVoiceProcessingEnabled { try? input.setVoiceProcessingEnabled(true) }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw SpeechListener.ListeningError.unavailable }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(into: pipeline))
        engine.prepare()
        try engine.start()
    }

    /// Made outside of the main actor: the system calls it on its audio thread.
    private nonisolated static func tap(into pipeline: AudioPipeline) -> AVAudioNodeTapBlock {
        { buffer, _ in pipeline.take(buffer) }
    }
}

/// Reads the sound of a recording or a video, faster than it plays.
nonisolated enum MediaFile {
    enum ReadingError: LocalizedError {
        case noSound
        var errorDescription: String? { String(localized: "There is no sound in this file.") }
    }

    static func read(_ url: URL, into pipeline: AudioPipeline, onProgress: @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw ReadingError.noSound }
        let duration = try await asset.load(.duration).seconds
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ReadingError.noSound }
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            pipeline.take(sample)
            count += 1
            if count.isMultiple(of: 50) {
                // Keeps the reader from running far ahead and filling the memory.
                await pipeline.drain()
                if duration > 0 { onProgress(min(1, sample.presentationTimeStamp.seconds / duration)) }
            }
        }
        if reader.status == .failed { throw reader.error ?? ReadingError.noSound }
        await pipeline.drain()
        onProgress(1)
    }
}

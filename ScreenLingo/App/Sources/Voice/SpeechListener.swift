@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Speech

/// Turns the audio it is given into text in one language, on the device.
actor SpeechListener {
    struct Heard: Sendable {
        var text: String
        var start: TimeInterval
        var end: TimeInterval
        var isFinal: Bool
        var confidence: Double
    }

    enum ListeningError: LocalizedError {
        case unsupported(Language), unavailable

        var errorDescription: String? {
            switch self {
            case .unsupported(let language):
                String(localized: "The iPhone cannot transcribe \(language.name(in: .current)) yet.")
            case .unavailable: String(localized: "Speech recognition is not available on this device.")
            }
        }
    }

    let language: Language
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>
    private nonisolated let feedback: AsyncStream<AnalyzerInput>.Continuation

    init(_ language: Language) async throws {
        guard SpeechTranscriber.isAvailable else { throw ListeningError.unavailable }
        guard let locale = await Self.locale(for: language) else { throw ListeningError.unsupported(language) }
        self.language = language
        transcriber = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
            attributeOptions: [.audioTimeRange, .transcriptionConfidence]
        )
        analyzer = SpeechAnalyzer(modules: [transcriber])
        (input, feedback) = AsyncStream.makeStream()
    }

    static func locale(for language: Language) async -> Locale? {
        if let exact = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language.code)) { return exact }
        return await SpeechTranscriber.supportedLocales.first { Language($0.identifier(.bcp47)).matches(language) }
    }

    /// Downloads what the language needs, the first time it is used.
    func prepare(onDownload: @escaping @Sendable (Double) -> Void) async throws -> AVAudioFormat {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            let progress = request.progress
            let watcher = Task {
                while !Task.isCancelled {
                    onDownload(progress.fractionCompleted)
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            defer { watcher.cancel() }
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw ListeningError.unavailable
        }
        try await analyzer.prepareToAnalyze(in: format)
        return format
    }

    /// Starts listening. The stream ends after `finish()`, once everything has been transcribed.
    func start() async throws -> AsyncThrowingStream<Heard, any Error> {
        try await analyzer.start(inputSequence: input)
        let results = transcriber.results
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await result in results {
                        continuation.yield(Heard(
                            text: String(result.text.characters), start: result.range.start.seconds,
                            end: result.range.end.seconds, isFinal: result.isFinal, confidence: Self.confidence(of: result.text)
                        ))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    nonisolated func feed(_ buffer: AVAudioPCMBuffer) {
        feedback.yield(AnalyzerInput(buffer: buffer))
    }

    func finish() async {
        feedback.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
    }

    func cancel() async {
        feedback.finish()
        await analyzer.cancelAndFinishNow()
    }

    private static func confidence(of text: AttributedString) -> Double {
        var sum = 0.0, count = 0.0
        for run in text.runs {
            guard let confidence = run.transcriptionConfidence else { continue }
            let length = Double(text[run.range].characters.count)
            sum += confidence * length
            count += length
        }
        return count == 0 ? 0.5 : sum / count
    }
}

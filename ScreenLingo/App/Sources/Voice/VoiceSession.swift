import ActivityKit
import AVFoundation
import Foundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import UIKit

/// Listens to someone, to the phone or to a file, and writes down what is said in two languages.
@Observable
final class VoiceSession {
    enum Mode: Hashable {
        /// Speech around the iPhone.
        case captions
        /// What another app is playing.
        case phone
        /// Two people, two languages.
        case conversation
        case file(URL)
    }

    enum Phase: Equatable {
        case idle
        case downloading(Double)
        case starting
        case listening
        case paused
        /// The audio is over and the last sentences are on their way.
        case finishing
    }

    private(set) var mode = Mode.captions
    private(set) var phase = Phase.idle
    private(set) var transcript: Transcript?
    private(set) var provisional: TranscriptLine?
    private(set) var failure: TranslationFailure?
    private(set) var problem: String?
    /// How far a file has been read.
    private(set) var progress: Double?
    /// In a conversation, the only side listened to; `nil` recognises who is speaking.
    var lockedSide: Int? { didSet { arbiter?.lockedSide = lockedSide } }

    @ObservationIgnored private let window: FloatingWindow
    @ObservationIgnored private let center: TranslationCenter
    @ObservationIgnored private let library: TranscriptLibrary
    @ObservationIgnored private var preferences: Preferences

    @ObservationIgnored private var assembler = CaptionAssembler()
    @ObservationIgnored private var arbiter: ConversationArbiter?
    @ObservationIgnored private var sorter = SpeakerSorter()
    @ObservationIgnored private var listeners: [SpeechListener] = []
    @ObservationIgnored private var pipeline: AudioPipeline?
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var capture: ScreenCapture?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var translations: [Task<Void, Never>] = []
    @ObservationIgnored private var activity: Activity<CaptionsActivity>?
    @ObservationIgnored private var lastActivityUpdate = Date.distantPast
    @ObservationIgnored private var draft: (text: String, time: Date) = ("", .distantPast)
    /// Provisional words change all the time: they are translated on the device only, for free.
    @ObservationIgnored private let drafter = Translator(
        engines: .init(final: AppleTranslator(usesIntelligence: false)), cache: TranslationCache(file: nil)
    )

    init(window: FloatingWindow, center: TranslationCenter, library: TranscriptLibrary, preferences: Preferences) {
        self.window = window
        self.center = center
        self.library = library
        self.preferences = preferences
    }

    var isActive: Bool { phase != .idle }
    var time: TimeInterval { pipeline?.time ?? 0 }
    var level: Float { pipeline?.level ?? 0 }

    /// A file is opened to be read later; everything else is kept only when it is wanted.
    var keepsTranscript: Bool { preferences.voice.keepsTranscripts || mode.isFile }

    /// The two languages of a conversation: the reader's, then the other person's.
    var sides: [Language] { [preferences.target, preferences.voice.partner] }

    // MARK: Controls

    func start(_ mode: Mode) {
        guard phase == .idle else { return }
        self.mode = mode
        problem = nil
        failure = nil
        provisional = nil
        progress = nil
        assembler = CaptionAssembler()
        sorter = SpeakerSorter()
        lockedSide = nil
        phase = .starting
        transcript = Transcript(title: title(for: mode), origin: mode.origin, target: preferences.target)
        tasks = [Task { await run(mode) }]
    }

    func setPaused(_ paused: Bool) {
        guard phase == .listening || phase == .paused else { return }
        phase = paused ? .paused : .listening
        window.setPaused(paused)
        if paused { microphone?.pause() } else { try? microphone?.resume() }
        updateActivity(isImportant: true)
    }

    /// Stops listening. What was already said is still written down and translated.
    func stop() {
        switch phase {
        case .idle, .finishing: break
        case .downloading, .starting: end()
        case .listening, .paused: Task { await finish() }
        }
    }

    func apply(_ preferences: Preferences) {
        self.preferences = preferences
        guard isActive, let style = windowStyle else { return }
        Task { await window.painter.setStyle(style) }
    }

    func dismissProblem() { problem = nil }

    func toggleStar(_ id: UUID) {
        assembler.toggleStar(id)
        publish()
    }

    func addNote(_ text: String) {
        transcript?.notes.append(.init(time: time, text: text))
        save()
    }

    func addPhoto(_ data: Data) {
        guard let id = transcript?.id else { return }
        let name = "\(UUID().uuidString).jpg"
        library.add(data, as: name, to: id)
        transcript?.notes.append(.init(time: time, text: "", photo: name))
        save()
    }

    // MARK: Running

    private func run(_ mode: Mode) async {
        do {
            if mode.usesMicrophone, await !AVAudioApplication.requestRecordPermission() {
                throw SetupError.noMicrophone
            }
            let languages = mode == .conversation ? sides : [preferences.voice.source]
            guard Set(languages).count == languages.count else { throw SetupError.sameLanguage }
            var format: AVAudioFormat?
            listeners = []
            for language in languages {
                let listener = try await SpeechListener(language)
                let needed = try await listener.prepare { [weak self] progress in
                    Task { @MainActor in self?.showDownload(progress) }
                }
                format = format ?? needed
                listeners.append(listener)
            }
            try Task.checkCancellation()
            guard let format, let id = transcript?.id else { throw SpeechListener.ListeningError.unavailable }
            phase = .starting

            let recording = keepsTranscript && preferences.voice.keepsRecording ? library.file("audio.m4a", of: id) : nil
            if recording != nil { transcript?.audio = "audio.m4a" }
            let pipeline = try AudioPipeline(format: format, listeners: listeners, recording: recording)
            self.pipeline = pipeline
            if mode == .conversation { arbiter = ConversationArbiter(languages: sides, detector: .system) }
            for (side, listener) in listeners.enumerated() { try await follow(listener, side: side) }

            switch mode {
            case .captions, .conversation:
                let microphone = Microphone()
                self.microphone = microphone
                try await microphone.start(
                    into: pipeline, input: preferences.voice.microphone,
                    cancelsEcho: mode == .conversation && preferences.voice.readsAloud
                )
                didStart()
            case .phone: try await captureAudio(into: pipeline)
            case .file(let url):
                didStart()
                let isScoped = url.startAccessingSecurityScopedResource()
                defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                try await MediaFile.read(url, into: pipeline) { [weak self] progress in
                    Task { @MainActor in self?.progress = progress }
                }
                await finish()
            }
        } catch is CancellationError {
            end()
        } catch {
            problem = error.localizedDescription
            end()
        }
    }

    private enum SetupError: LocalizedError {
        case noMicrophone, sameLanguage
        var errorDescription: String? {
            switch self {
            case .noMicrophone: String(localized: "Allow the microphone for ScreenLingo in the Settings of the iPhone.")
            case .sameLanguage: String(localized: "Choose two different languages for a conversation.")
            }
        }
    }

    private func showDownload(_ progress: Double) {
        if phase == .starting || phase.isDownloading { phase = .downloading(progress) }
    }

    private func didStart() {
        phase = .listening
        startActivity()
        tasks.append(Task {
            if let style = windowStyle { await window.painter.setStyle(style) }
            if mode == .phone { try? await window.prepare() }
            await showInWindow()
            if mode == .phone { await window.open() }
        })
        window.onClose = { [weak self] in if self?.mode == .phone { self?.stop() } }
        window.onPause = { [weak self] in self?.setPaused($0) }
        window.onFailure = { [weak self] in self?.problem = $0 }
        tasks.append(Task { [weak self] in
            // A crash or an empty battery costs a few seconds, not the whole recording.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                self?.save()
            }
        })
    }

    private func captureAudio(into pipeline: AudioPipeline) async throws {
        guard ScreenCapture.isSupported else { throw SpeechListener.ListeningError.unavailable }
        try await window.prepare()
        let capture = ScreenCapture()
        self.capture = capture
        capture.onAudio = { pipeline.take($0) }
        capture.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .started: if phase == .starting { didStart() }
            case .declined: if phase == .starting { end() }
            case .ended: stop()
            case .failed(let message):
                problem = message
                if phase == .starting { end() } else { stop() }
            }
        }
        capture.request(audio: true)
    }

    private func finish() async {
        guard phase == .listening || phase == .paused else { return }
        phase = .finishing
        microphone?.stop()
        await capture?.stop()
        await pipeline?.drain()
        for listener in listeners { await listener.finish() }
        // The streams of the recognisers end by themselves once they have said everything.
        for task in tasks.dropFirst().prefix(listeners.count) { await task.value }
        if let certain = arbiter?.finish() { certain.forEach(accept) }
        for task in translations { await task.value }
        await pipeline?.finish()
        save()
        library.keepNewest(preferences.voice.transcriptLimit)
        end()
    }

    private func end() {
        tasks.forEach { $0.cancel() }
        tasks = []
        translations = []
        microphone?.stop()
        microphone = nil
        let capture = capture, listeners = listeners
        self.capture = nil
        self.listeners = []
        pipeline = nil
        arbiter = nil
        provisional = nil
        phase = .idle
        window.close()
        endActivity()
        if transcript?.lines.isEmpty ?? true, transcript?.notes.isEmpty ?? true {
            // Nothing was said: an empty recording is not worth keeping.
            if let id = transcript?.id { library.delete(id) }
            transcript = nil
        }
        Task {
            await capture?.stop()
            for listener in listeners { await listener.cancel() }
            await center.cache.save()
        }
    }

    // MARK: Hearing

    private func follow(_ listener: SpeechListener, side: Int) async throws {
        let results = try await listener.start()
        tasks.append(Task { [weak self] in
            do {
                for try await heard in results { self?.receive(heard, side: side) }
            } catch {
                self?.recognizerDidFail(error)
            }
        })
    }

    private func recognizerDidFail(_ error: any Error) {
        guard phase == .listening || phase == .paused else { return }
        problem = error.localizedDescription
        stop()
    }

    private func receive(_ heard: SpeechListener.Heard, side: Int) {
        guard arbiter != nil else {
            if heard.isFinal {
                add(heard.text, heard.start, heard.end, language: preferences.voice.source, side: nil)
            } else {
                assembler.add(
                    heard.text, start: heard.start, end: heard.end, isFinal: false, language: preferences.voice.source
                )
                showProvisional()
            }
            return
        }
        let certain = arbiter?.add(.init(
            side: side, text: heard.text, start: heard.start, end: heard.end, isFinal: heard.isFinal,
            confidence: heard.confidence
        )) ?? []
        certain.forEach(accept)
        if let now = arbiter?.provisional {
            assembler.add(now.text, start: now.start, end: now.end, isFinal: false, language: sides[now.side], speaker: now.side + 1)
        } else {
            assembler.add("", start: heard.start, end: heard.end, isFinal: false)
        }
        showProvisional()
    }

    private func accept(_ hearing: ConversationArbiter.Hearing) {
        add(hearing.text, hearing.start, hearing.end, language: sides[hearing.side], side: hearing.side)
    }

    private func add(_ text: String, _ start: TimeInterval, _ end: TimeInterval, language: Language, side: Int?) {
        let lines = assembler.add(text, start: start, end: end, isFinal: true, language: language, speaker: side.map { $0 + 1 })
        guard !lines.isEmpty else { return }
        draft = ("", .distantPast)
        publish()
        translations.append(Task { await translate(lines, from: language) })
        translations.removeAll(where: \.isCancelled)
        if side == nil, preferences.voice.separatesSpeakers { tellVoicesApart(lines) }
    }

    private func tellVoicesApart(_ lines: [TranscriptLine]) {
        guard let pipeline else { return }
        Task {
            for line in lines {
                guard let voice = await pipeline.voice(from: line.start, to: line.end) else { continue }
                assembler.setSpeaker(sorter.speaker(for: voice), for: line.id)
            }
            publish()
        }
    }

    // MARK: Translating

    /// In a conversation each side is translated into the other's language.
    private func target(for language: Language) -> Language {
        mode == .conversation && language.matches(preferences.target) ? preferences.voice.partner : preferences.target
    }

    private func translate(_ lines: [TranscriptLine], from language: Language) async {
        let target = target(for: language)
        guard !language.matches(target) else { return }
        let segments = lines.enumerated().map { Segment(id: $0.offset, text: $0.element.text) }
        let recent = assembler.lines.dropLast(lines.count).suffix(6).compactMap { line in
            line.translation.map { TranslatedPair(source: line.text, target: $0) }
        }
        var request = preferences.request(segments, kind: .speech, source: language, isLive: true, recent: recent)
        request.target = target
        var problem: TranslationFailure?
        for await event in center.translator.events(for: request) {
            switch event {
            case .texts(let texts, _):
                for (id, text) in texts where lines.indices.contains(id) { assembler.setTranslation(text, for: lines[id].id) }
                publish()
            case .failure(let failure, _): problem = failure
            case .detected: break
            }
        }
        failure = problem
        if preferences.voice.readsAloud, mode != .phone { readAloud(lines, in: target) }
    }

    private func showProvisional() {
        provisional = assembler.provisional
        if let line = provisional, let language = line.language {
            let target = target(for: language)
            // A few words more do not change much: wait for enough of them, or enough time.
            if line.text != draft.text, -draft.time.timeIntervalSinceNow > 0.7, !language.matches(target) {
                draft = (line.text, .now)
                Task {
                    guard let text = try? await drafter.translate(line.text, from: language, to: target, kind: .speech) else { return }
                    assembler.setTranslation(text, for: line.id)
                    provisional = assembler.provisional
                    await showInWindow()
                }
            }
        }
        Task { await showInWindow() }
        updateActivity()
    }

    private func readAloud(_ lines: [TranscriptLine], in language: Language) {
        let ids = Set(lines.map(\.id))
        let text = assembler.lines.filter { ids.contains($0.id) }.compactMap(\.translation).joined(separator: " ")
        guard !text.isEmpty else { return }
        // With headphones the microphone does not hear the voice, so nobody is cut off.
        let isPrivate = AVAudioSession.sharedInstance().currentRoute.outputs.allSatisfy { $0.portType != .builtInSpeaker }
        if !isPrivate { pipeline?.setMuted(true) }
        Speaker.shared.enqueue(text, in: language) { [weak self] in self?.pipeline?.setMuted(false) }
    }

    // MARK: Showing

    private func publish() {
        transcript?.lines = assembler.lines
        provisional = assembler.provisional
        Task { await showInWindow() }
        updateActivity(isImportant: true)
    }

    private func save() {
        guard keepsTranscript, let transcript, !transcript.lines.isEmpty || !transcript.notes.isEmpty else { return }
        library.save(transcript)
    }

    private var windowStyle: WindowStyle? {
        var style = WindowStyle(preferences.live)
        style.showsOriginal = preferences.voice.showsOriginal
        style.textScale = preferences.voice.textScale
        return style
    }

    private func showInWindow() async {
        let lines = (assembler.lines.suffix(6) + [assembler.provisional].compactMap(\.self)).map { line in
            WindowContent.Line(
                id: line.id.hashValue, source: line.text, translation: line.translation,
                isDraft: line.id == assembler.provisional?.id, speaker: line.speaker.map { "\($0)" }
            )
        }
        await window.painter.show(WindowContent(
            body: lines.isEmpty ? .message(String(localized: "Listening…")) : .lines(lines, followsEnd: true),
            note: failure?.message
        ))
    }

    private func title(for mode: Mode) -> String {
        if case .file(let url) = mode { return url.deletingPathExtension().lastPathComponent }
        return Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())
    }

    // MARK: Live Activity

    private func startActivity() {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let languages = (mode == .conversation ? sides : [preferences.voice.source, preferences.target])
            .map(\.localName).joined(separator: mode == .conversation ? " · " : " → ")
        activity = try? Activity.request(
            attributes: CaptionsActivity(startDate: .now, languages: languages),
            content: .init(state: .init(text: "", source: "", isPaused: false), staleDate: nil)
        )
    }

    private func updateActivity(isImportant: Bool = false) {
        guard let current = activity, isImportant || -lastActivityUpdate.timeIntervalSinceNow > 1.2 else { return }
        lastActivityUpdate = .now
        let line = assembler.provisional?.translation == nil ? assembler.lines.last : assembler.provisional
        let state = CaptionsActivity.ContentState(
            text: line?.translation ?? line?.text ?? "", source: line?.translation == nil ? "" : line?.text ?? "",
            isPaused: phase == .paused
        )
        nonisolated(unsafe) let activity = current
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }

    private func endActivity() {
        guard let current = activity else { return }
        self.activity = nil
        nonisolated(unsafe) let activity = current
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}

extension VoiceSession.Phase {
    var isDownloading: Bool { if case .downloading = self { true } else { false } }
}

private extension VoiceSession.Mode {
    var usesMicrophone: Bool { self == .captions || self == .conversation }

    var origin: Transcript.Origin {
        switch self {
        case .captions: .microphone
        case .phone: .phoneAudio
        case .conversation: .conversation
        case .file: .file
        }
    }
}

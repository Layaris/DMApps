import CoreGraphics
import CoreVideo
import Foundation
import os
import ScreenLingoCore
import ScreenLingoKit

/// Reads the screen, keeps track of what is on it and has it translated.
actor ScreenReader {
    enum Update: Sendable {
        case lines([WindowContent.Line])
        case detected(Language)
        /// `nil` when translations arrive again.
        case failure(TranslationFailure?)
    }

    private let mailbox: FrameMailbox
    private let painter: WindowPainter
    private let translator: Translator
    private let onUpdate: @Sendable (Update) -> Void

    private var preferences: Preferences
    private var isPaused = false

    private let log = Logger(subsystem: "app.screenlingo", category: "reader")
    private let preparer = FramePreparer()
    private let detector = LanguageDetector.system
    private var gate = ChangeGate()
    private var tracker = BlockTracker()
    private var board = LiveBoard()
    private var echo = EchoFilter()
    private var screen: Screen?
    /// The picture the window shows, in picture mode, and where on the screen it was taken.
    private var snapshot: (image: CGImage, region: CGRect, surroundings: [Int: Surroundings])?
    private var failure: TranslationFailure?
    private var requests = 0
    /// In clipboard mode, the language of what was copied last, and whether the text on show is an
    /// answer to it: the reader's own words then go into that language.
    private var partner: Language?
    private var answersIn: Language?

    /// A frame ready to be read.
    private struct Screen {
        var number: Int
        var buffer: CVPixelBuffer
        var window: CGRect?
        var region: CGRect
        var signature: FrameSignature
    }

    init(
        mailbox: FrameMailbox, painter: WindowPainter, translator: Translator, preferences: Preferences,
        onUpdate: @escaping @Sendable (Update) -> Void
    ) {
        self.mailbox = mailbox
        self.painter = painter
        self.translator = translator
        self.preferences = preferences
        self.onUpdate = onUpdate
    }

    func apply(_ preferences: Preferences) async {
        let old = self.preferences
        self.preferences = preferences
        let changesTranslation = (old.target, old.source, old.engine) != (preferences.target, preferences.source, preferences.engine)
            || old.tone != preferences.tone || old.activeGlossary != preferences.activeGlossary
            || old.instructions != preferences.instructions
        if changesTranslation { board.reset() }
        if old.live.scope != preferences.live.scope { tracker.reset() }
        gate.reset()
        screen = nil
        await paint()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if !paused { gate.reset() }
    }

    // MARK: Reading

    /// Follows the screen until the task is cancelled. A still screen sends no frames, so this
    /// looks at the latest one on its own clock: that is also how it notices a scroll has ended.
    func run() async {
        await paint()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(90))
            // With several requests on the way, reading more would only lengthen the queue.
            guard !isPaused, requests < 4, let frame = mailbox.latest else { continue }
            if screen?.number != frame.number { screen = prepare(frame) }
            guard let screen, gate.shouldRead(screen.signature, at: now, masking: mask(of: screen)) else { continue }
            await read(screen)
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func prepare(_ frame: ScreenFrame) -> Screen? {
        guard let buffer = preparer.upright(frame) else { return nil }
        let locator = WindowLocator(aspectRatio: preferences.live.shape.aspectRatio)
        return buffer.withPixels { pixels in
            let window = locator.locate(in: pixels)
            let region = self.region(in: pixels.bounds.size, window: window)
            guard let view = pixels.cropped(to: region) else { return nil }
            return Screen(
                number: frame.number, buffer: buffer, window: window, region: region, signature: FrameSignature(view)
            )
        } ?? nil
    }

    /// The part of the screen to read, in pixels.
    private func region(in size: CGSize, window: CGRect?) -> CGRect {
        let bounds = CGRect(origin: .zero, size: size)
        var region = bounds
        switch preferences.live.scope {
        case .fixedArea:
            let area = preferences.live.area
            region = CGRect(
                x: area.minX * size.width, y: area.minY * size.height,
                width: area.width * size.width, height: area.height * size.height
            )
        case .nearWindow:
            guard let window else { break }
            let reach = window.height * 0.9
            region = CGRect(x: 0, y: window.minY - reach, width: size.width, height: window.height + reach * 2)
            // A picture shows one side only: the one with more room.
            if preferences.live.content == .picture {
                region = window.minY > size.height - window.maxY
                    ? CGRect(x: 0, y: window.minY - reach, width: size.width, height: reach)
                    : CGRect(x: 0, y: window.maxY, width: size.width, height: reach)
            }
        case .wholeScreen, .network, .clipboard: break
        }
        region = region.intersection(bounds).integral
        return region.isNull || region.width < 40 || region.height < 20 ? bounds : region
    }

    private func mask(of screen: Screen) -> CGRect? {
        guard let window = screen.window?.intersection(screen.region), !window.isNull else { return nil }
        return CGRect(
            x: (window.minX - screen.region.minX) / screen.region.width,
            y: (window.minY - screen.region.minY) / screen.region.height,
            width: window.width / screen.region.width, height: window.height / screen.region.height
        )
    }

    private func read(_ screen: Screen) async {
        let recognizer = TextRecognizer(languages: preferences.source.map { [$0] } ?? [])
        // A captured frame is never written to again.
        nonisolated(unsafe) let buffer = screen.buffer
        let lines: [RecognizedLine]
        do {
            lines = try await recognizer.lines(in: buffer, region: screen.region)
        } catch {
            log.error("The screen could not be read: \(error)")
            gate.reset()
            return
        }
        log.info("Read \(lines.count) lines")
        // While this was reading the user may have changed the settings or scrolled on; the texts
        // are still the newest there are.
        let external = echo.external(lines, window: screen.window)
        let blocks = BlockAssembler(style: .interface).blocks(from: external).filter(needsTranslation)
        let segments = board.show(tracker.update(with: blocks), at: now)
        takeSnapshot(of: screen)
        await paint()
        if !segments.isEmpty { translate(segments) }
    }

    /// Texts copied to the clipboard go the same way as texts read from the screen.
    func show(_ text: String) async {
        let language = detector.language(of: text)
        let isOwn = language?.matches(preferences.target) ?? false
        if !isOwn { partner = language ?? partner }
        let answersIn = isOwn ? preferences.source ?? partner ?? (preferences.target.base == "en" ? nil : .english) : nil
        if answersIn != self.answersIn { board.reset() }
        self.answersIn = answersIn
        let blocks = text.split { $0.isNewline }.enumerated().map { index, line in
            TextBlock(
                id: index, text: String(line), frame: CGRect(x: 0, y: index * 40, width: 400, height: 30), glyphSize: 30
            )
        }
        tracker.reset()
        let segments = board.show(tracker.update(with: blocks), at: now)
        await paint()
        if !segments.isEmpty { translate(segments) }
    }

    /// Leaves out numbers, icons and what is already in the reader's language.
    private func needsTranslation(_ block: TextBlock) -> Bool {
        let profile = ScriptProfile(block.text)
        guard !profile.hasNoLetters, profile.letters > 1 || profile.han + profile.kana + profile.hangul > 0 else {
            return false
        }
        // Two short words prove little about their language.
        if let proven = profile.provenLanguage { return !proven.matches(preferences.target) }
        guard profile.letters >= 8 else { return true }
        let hints = preferences.source.map { [$0] } ?? []
        return detector.language(of: block.text, hints: hints).map { !$0.matches(preferences.target) } ?? true
    }

    // MARK: Translating

    private func translate(_ segments: [Segment]) {
        requests += 1
        var request = preferences.request(segments, kind: .screen, isLive: true, recent: board.recentPairs())
        if preferences.live.scope == .clipboard {
            request.kind = .message
            if let answersIn { (request.source, request.target) = (preferences.target, answersIn) }
        }
        Task {
            var problem: TranslationFailure?
            for await event in translator.events(for: request) {
                switch event {
                case .texts(let texts, let stage):
                    board.receive(texts, stage, for: segments)
                    await paint()
                case .detected(let language): onUpdate(.detected(language))
                case .failure(let failure, _): problem = failure
                }
            }
            board.finish(segments, at: now)
            requests -= 1
            if problem != .cancelled, problem != failure {
                failure = problem
                onUpdate(.failure(problem))
                await paint()
            }
            // A text without its final version is asked for again once its wait is over.
            if problem != nil { gate.reset() }
        }
    }

    // MARK: Showing

    private func takeSnapshot(of screen: Screen) {
        guard preferences.live.content == .picture, preferences.live.scope != .network,
              let image = preparer.image(of: screen.buffer, region: screen.region) else {
            snapshot = nil
            return
        }
        let blocks = board.items.map { inRegion($0.source, screen.region) }
        let surroundings = screen.buffer.withPixels { pixels in
            pixels.cropped(to: screen.region).map { SurroundingsReader($0).surroundings(of: blocks) }
        } ?? nil
        snapshot = (image, screen.region, Dictionary(uniqueKeysWithValues: zip(board.items.map(\.id), surroundings ?? [])))
    }

    /// A block with its place in the picture the window shows.
    private func inRegion(_ block: TextBlock, _ region: CGRect) -> TextBlock {
        var block = block
        block.frame = block.frame.offsetBy(dx: -region.minX, dy: -region.minY)
        return block
    }

    private func paint() async {
        let lines = board.items.map { item in
            WindowContent.Line(
                id: item.id, source: item.source.text, translation: item.translation, isDraft: item.stage == .draft
            )
        }
        echo.remember(translations: lines.compactMap(\.translation), originals: lines.map(\.source))
        onUpdate(.lines(lines))

        let note = failure.map(\.message)
        if let snapshot, preferences.live.content == .picture {
            let sources = board.items.map { inRegion($0.source, snapshot.region) }
            let blocks = zip(zip(board.items, sources), TypeSizes.sizes(of: sources)).map { pair, size in
                TranslatedBlock(
                    pair.1, translation: pair.0.translation, surroundings: snapshot.surroundings[pair.0.id], typeSize: size
                )
            }
            await painter.show(WindowContent(body: .picture(snapshot.image, blocks: blocks), note: note))
        } else if lines.isEmpty {
            await painter.show(WindowContent(body: .message(emptyMessage), note: note))
        } else {
            await painter.show(WindowContent(body: .lines(lines, followsEnd: false), note: note))
        }
    }

    private var emptyMessage: String {
        switch preferences.live.scope {
        case .clipboard: String(localized: "Copy a text to see it here")
        default: String(localized: "No text to translate here")
        }
    }
}

import Foundation

public enum TranslationStage: Int, Sendable, Comparable, Codable {
    /// From the fast engine; a better version may follow.
    case draft
    case final

    public static func < (a: TranslationStage, b: TranslationStage) -> Bool { a.rawValue < b.rawValue }
}

public enum TranslationEvent: Sendable, Equatable {
    case texts([Int: String], TranslationStage)
    case detected(Language)
    /// An engine failed. What was already translated stays valid.
    case failure(TranslationFailure, isFatal: Bool)
}

/// Runs a request through the engines: the cache first, then a quick draft from the device, then
/// the final version from the chosen engine. When that one is down the draft stands, and the
/// engine is tried again after a pause.
public actor Translator {
    public struct Engines: Sendable {
        /// Instant, on the device.
        public var draft: (any TranslationEngine)?
        /// The better, slower one.
        public var final: (any TranslationEngine)?
        /// Whether the draft is shown at once, or only takes over when the final engine is down.
        public var showsDraft: Bool

        public init(
            draft: (any TranslationEngine)? = nil, final: (any TranslationEngine)? = nil, showsDraft: Bool = true
        ) {
            self.draft = draft
            self.final = final
            self.showsDraft = showsDraft
        }
    }

    private var engines: Engines
    private let cache: TranslationCache
    private var restingUntil: [String: Date] = [:]
    private let now: @Sendable () -> Date

    public init(
        engines: Engines = Engines(), cache: TranslationCache = TranslationCache(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.engines = engines
        self.cache = cache
        self.now = now
    }

    public func setEngines(_ engines: Engines) {
        self.engines = engines
        restingUntil = [:]
    }

    /// Translates everything and returns the best version of each text.
    public func translate(_ request: TranslationRequest) async throws -> [Int: String] {
        var result: [Int: String] = [:]
        var failure: TranslationFailure?
        for await event in events(for: request) {
            switch event {
            case .texts(let texts, _): result.merge(texts) { $1 }
            case .failure(let error, isFatal: true): failure = error
            default: break
            }
        }
        if result.isEmpty, !request.segments.isEmpty { throw failure ?? .badResponse }
        return result
    }

    public func translate(
        _ text: String, from source: Language? = nil, to target: Language, kind: TextKind = .article
    ) async throws -> String {
        let request = TranslationRequest(
            segments: [Segment(id: 0, text: text)], source: source, target: target, kind: kind
        )
        return try await translate(request)[0] ?? text
    }

    public nonisolated func events(for request: TranslationRequest) -> AsyncStream<TranslationEvent> {
        AsyncStream { continuation in
            let task = Task {
                await run(request) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Running a request

    private func run(
        _ request: TranslationRequest, _ report: @escaping @Sendable (TranslationEvent) -> Void
    ) async {
        var request = request
        request.segments = passThrough(request.segments, report)
        guard !request.segments.isEmpty else { return }

        guard let final = engines.final else {
            guard let draft = engines.draft else {
                report(.failure(.missingKey, isFatal: true))
                return
            }
            await use(draft, for: request, stage: .final, isLastResort: true, report)
            return
        }

        let open = await answerFromCache(request, engine: final, stage: .final, report)
        guard !open.isEmpty else { return }
        request.segments = open

        guard let draft = engines.draft, draft.identifier != final.identifier else {
            await use(final, for: request, stage: .final, isLastResort: true, report)
            return
        }
        // A draft that arrives after the final version must not overwrite it.
        let gate = StageGate(report)
        guard engines.showsDraft else {
            await use(final, for: request, stage: .final, isLastResort: false, gate.report)
            request.segments.removeAll { gate.isFinished($0.id) }
            guard !request.segments.isEmpty, !Task.isCancelled else { return }
            await use(draft, for: request, stage: .draft, isLastResort: false, gate.reportDraft)
            if !gate.hasTexts, let failure = gate.failure { report(.failure(failure, isFatal: true)) }
            return
        }
        let work = request
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await self.use(draft, for: work, stage: .draft, isLastResort: false, gate.reportDraft)
            }
            group.addTask {
                await self.use(final, for: work, stage: .final, isLastResort: false, gate.report)
            }
        }
        if !gate.hasTexts, let failure = gate.failure { report(.failure(failure, isFatal: true)) }
    }

    /// Texts with nothing to translate go straight through.
    private func passThrough(
        _ segments: [Segment], _ report: (TranslationEvent) -> Void
    ) -> [Segment] {
        let (plain, open) = segments.reduce(into: ([Int: String](), [Segment]())) { parts, segment in
            if ScriptProfile(segment.text).hasNoLetters {
                parts.0[segment.id] = segment.text
            } else {
                parts.1.append(segment)
            }
        }
        if !plain.isEmpty { report(.texts(plain, .final)) }
        return open
    }

    private func answerFromCache(
        _ request: TranslationRequest, engine: any TranslationEngine, stage: TranslationStage,
        _ report: (TranslationEvent) -> Void
    ) async -> [Segment] {
        var known: [Int: String] = [:]
        var open: [Segment] = []
        for segment in request.segments {
            if let text = await cache.text(for: key(segment, request, engine)) {
                known[segment.id] = text
            } else {
                open.append(segment)
            }
        }
        if !known.isEmpty { report(.texts(known, stage)) }
        return open
    }

    private func use(
        _ engine: any TranslationEngine, for request: TranslationRequest, stage: TranslationStage,
        isLastResort: Bool, _ report: @escaping @Sendable (TranslationEvent) -> Void
    ) async {
        var request = request
        request.segments = await answerFromCache(request, engine: engine, stage: stage, report)
        guard !request.segments.isEmpty else { return }
        if let rest = restingUntil[engine.identifier], rest > now(), !isLastResort { return }

        for batch in RequestSplitter.split(request) {
            guard !Task.isCancelled else { return }
            do {
                let result = try await engine.translate(batch)
                restingUntil[engine.identifier] = nil
                report(.texts(result.texts, stage))
                if let language = result.detectedSource { report(.detected(language)) }
                for segment in batch.segments {
                    guard let text = result.texts[segment.id] else { continue }
                    await cache.store(text, for: key(segment, batch, engine))
                }
            } catch {
                let failure = TranslationFailure(networkError: error)
                guard failure != .cancelled else { return }
                if failure.cooldown > 0 {
                    restingUntil[engine.identifier] = now().addingTimeInterval(failure.cooldown)
                }
                report(.failure(failure, isFatal: isLastResort))
                return
            }
        }
    }

    private func key(
        _ segment: Segment, _ request: TranslationRequest, _ engine: any TranslationEngine
    ) -> TranslationCache.Key {
        let terms = request.glossary.entries(in: segment.text).map { "\($0.source)=\($0.target)" }
        let variant = [request.kind.rawValue, request.tone.rawValue, request.story, request.wishes] + terms
        return TranslationCache.Key(
            text: segment.text, engine: engine.identifier, target: request.target,
            variant: engine.isOnDevice ? terms.joined(separator: "|") : variant.joined(separator: "|")
        )
    }
}

/// Lets each text only improve: once its final version is out, a late draft is dropped.
private final class StageGate: @unchecked Sendable {
    private let lock = NSLock()
    private var finished: Set<Int> = []
    private var storedFailure: TranslationFailure?
    private var received = false
    private let next: @Sendable (TranslationEvent) -> Void

    init(_ next: @escaping @Sendable (TranslationEvent) -> Void) {
        self.next = next
    }

    func isFinished(_ id: Int) -> Bool { lock.withLock { finished.contains(id) } }
    var hasTexts: Bool { lock.withLock { received } }
    var failure: TranslationFailure? { lock.withLock { storedFailure } }

    /// A draft that fails is nobody's business while the final version may still come.
    @Sendable func reportDraft(_ event: TranslationEvent) {
        guard case .failure(let failure, _) = event else { return report(event) }
        lock.withLock { storedFailure = storedFailure ?? failure }
    }

    @Sendable func report(_ event: TranslationEvent) {
        let passed: TranslationEvent? = lock.withLock {
            switch event {
            case .texts(let texts, .final):
                finished.formUnion(texts.keys)
                received = true
                return event
            case .texts(let texts, .draft):
                let open = texts.filter { !finished.contains($0.key) }
                received = true
                return open.isEmpty ? nil : .texts(open, .draft)
            case .failure(let failure, _):
                storedFailure = failure
                return event
            case .detected:
                return event
            }
        }
        if let passed { next(passed) }
    }
}

/// Cuts long requests into pieces that come back quickly, and so appear as they are done.
enum RequestSplitter {
    static func split(_ request: TranslationRequest, characters: Int = 3500, items: Int = 60) -> [TranslationRequest] {
        var batches: [[Segment]] = [[]]
        var size = 0
        for segment in request.segments {
            let length = segment.text.count
            if !batches[batches.count - 1].isEmpty,
               size + length > characters || batches[batches.count - 1].count >= items {
                batches.append([])
                size = 0
            }
            batches[batches.count - 1].append(segment)
            size += length
        }
        return batches.map { segments in
            var part = request
            part.segments = segments
            return part
        }
    }
}

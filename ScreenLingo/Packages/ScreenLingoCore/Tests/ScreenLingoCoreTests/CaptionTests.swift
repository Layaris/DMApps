import Foundation
import Testing
@testable import ScreenLingoCore

@Suite struct CaptionTests {
    private let transcript = Transcript(
        title: "Lezione", date: Date(timeIntervalSince1970: 0), origin: .microphone, target: .italian,
        lines: [
            TranscriptLine(start: 0.5, end: 2, text: "Hello.", translation: "Ciao.", speaker: 1),
            TranscriptLine(start: 3661.25, end: 3662, text: "Bye.", isStarred: true),
        ]
    )

    @Test func finalReplacesProvisional() throws {
        var captions = CaptionAssembler()
        captions.add("Hello wor", start: 0, end: 1, isFinal: false)
        let id = try #require(captions.provisional?.id)
        captions.setTranslation("Ciao mon", for: id)
        #expect(captions.provisional?.translation == "Ciao mon")
        let done = captions.add("Hello world.", start: 0, end: 1.2, isFinal: true)
        #expect(done.map(\.id) == [id] && captions.provisional == nil)
        captions.setTranslation("Ciao mondo.", for: id)
        #expect(captions.lines[0].translation == "Ciao mondo.")
    }

    @Test func longSpeechIsCutAtSentences() {
        var captions = CaptionAssembler()
        captions.preferredLength = 30
        let lines = captions.add(
            "This is the first sentence. And here comes the second one! Costs 3.5 euros.", start: 10, end: 20, isFinal: true
        )
        #expect(lines.map(\.text) == ["This is the first sentence.", "And here comes the second one!", "Costs 3.5 euros."])
        #expect(lines[0].start == 10 && abs(lines[2].end - 20) < 0.001 && lines[0].end == lines[1].start)
        #expect(SentenceSplitter.split("今日は。元気？", preferredLength: 3) == ["今日は。", "元気？"])
    }

    @Test func exports() {
        let srt = TranscriptExporter.export(transcript, as: .srt)
        #expect(srt.hasPrefix("1\n00:00:00,500 --> 00:00:02,000\nHello.\nCiao.\n\n2\n01:01:01,250"))
        let vtt = TranscriptExporter.export(transcript, as: .vtt, content: .translation)
        #expect(vtt.hasPrefix("WEBVTT\n\n1\n00:00:00.500 --> 00:00:02.000\nCiao.\n"))
        #expect(TranscriptExporter.export(transcript, as: .markdown).contains("★"))
        #expect(TranscriptExporter.export(transcript, as: .text, content: .original).contains("[1:01:01]\nBye."))
    }

    @Test func subtitlesRoundTrip() {
        let lines = SubtitleParser.lines(from: TranscriptExporter.export(transcript, as: .srt, content: .original))
        #expect(lines.map(\.text) == ["Hello.", "Bye."] && lines[1].start == 3661.25)
        #expect(SubtitleParser.lines(from: "WEBVTT\n\n00:01.000 --> 00:02.000 align:start\n<i>Hi</i>\nthere")[0].text == "Hi\nthere")
    }

    @Test func voicesAreToldApart() throws {
        func voice(_ pitch: Double) -> [Float] {
            (0..<16_000).map { index in
                let t = Double(index) / 16_000
                return Float(0.3 * sin(2 * .pi * pitch * t) + 0.1 * sin(4 * .pi * pitch * t))
            }
        }
        var sorter = SpeakerSorter()
        let speakers = try [110.0, 210, 112, 205].map { pitch in
            sorter.speaker(for: try #require(VoiceFeatures.measure(voice(pitch), sampleRate: 16_000)))
        }
        #expect(speakers == [1, 2, 1, 2])
        #expect(VoiceFeatures.measure([Float](repeating: 0, count: 16_000), sampleRate: 16_000) == nil)
    }

    @Test func recordsAreStored() throws {
        let store = RecordStore<Transcript>(folder: FileManager.default.temporaryDirectory.appending(path: "\(UUID())"))
        try store.save(transcript)
        #expect(store.all() == [transcript])
        #expect(store.all()[0].matches("lezione") && !store.all()[0].matches("assente"))
        store.delete(transcript.id)
        #expect(store.all().isEmpty)
    }
}

@Suite struct ConversationTests {
    private func arbiter() -> ConversationArbiter {
        ConversationArbiter(languages: [.italian, .english], detector: LanguageDetector { text, _ in
            text.contains("the") ? .english : .italian
        })
    }

    private func heard(
        _ side: Int, _ text: String, _ start: Double, _ end: Double, _ confidence: Double, isFinal: Bool = true
    ) -> ConversationArbiter.Hearing {
        .init(side: side, text: text, start: start, end: end, isFinal: isFinal, confidence: confidence)
    }

    @Test func theLikelierLanguageWins() {
        var arbiter = arbiter()
        #expect(arbiter.add(heard(0, "uer is de steiscion", 0, 2, 0.4)).isEmpty)
        let certain = arbiter.add(heard(1, "where is the station", 0, 2.1, 0.9))
        #expect(certain.map(\.side) == [1])
    }

    @Test func piecesAreWeighedAgainstTheWhole() {
        var arbiter = arbiter()
        _ = arbiter.add(heard(1, "the state of", 0, 1.4, 0.3))
        _ = arbiter.add(heard(1, "the and the", 1.5, 3, 0.3, isFinal: false))
        #expect(arbiter.add(heard(0, "dove si trova la stazione dei treni", 0, 3, 0.9)).isEmpty)
        let certain = arbiter.add(heard(1, "the and the", 1.5, 3, 0.3))
        #expect(certain.map(\.text) == ["dove si trova la stazione dei treni"])
    }

    @Test func aLoneSentenceDoesNotWaitForever() {
        var arbiter = arbiter()
        #expect(arbiter.add(heard(0, "buongiorno a tutti", 0, 1, 0.8)).isEmpty)
        let certain = arbiter.add(heard(0, "come state", 4, 5, 0.8, isFinal: false))
        #expect(certain.map(\.text) == ["buongiorno a tutti"])
        #expect(arbiter.provisional?.text == "come state")
    }

    @Test func aLockedSideIsTakenAtOnce() {
        var arbiter = arbiter()
        arbiter.lockedSide = 1
        #expect(arbiter.add(heard(0, "ciao a tutti", 0, 1, 1)).isEmpty)
        #expect(arbiter.add(heard(1, "hello there", 0, 1, 0.2)).count == 1)
    }
}

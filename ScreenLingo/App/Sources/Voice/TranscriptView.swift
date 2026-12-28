import AVFoundation
import ScreenLingoCore
import ScreenLingoKit
import Observation
import SwiftUI

/// A finished transcript: read it, listen to it again, ask about it, take it elsewhere.
struct TranscriptView: View {
    let id: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var player = RecordingPlayer()
    @State private var onlyStarred = false
    @State private var opened: TranscriptLine?
    @State private var sheet: Sheet?
    @State private var isRenaming = false
    @State private var newName = ""
    @State private var renamedSpeaker: Int?
    @State private var isChoosingFolder = false
    @State private var isTranslating = false
    @State private var failure: TranslationFailure?

    private enum Sheet: Identifiable { case questions, export, language; var id: Self { self } }

    private var transcript: Transcript? { model.transcripts.transcript(id) }

    var body: some View {
        if let transcript {
            page(transcript)
        } else {
            ContentUnavailableView("This transcript was deleted", systemImage: "waveform")
        }
    }

    private func page(_ transcript: Transcript) -> some View {
        List {
            if let failure { FailureRow(failure: failure) }
            SummarySection(transcript: transcript) { failure = $0 }
            Section {
                ForEach(entries(of: transcript)) { entry in
                    switch entry {
                    case .line(let line): row(line, transcript)
                    case .note(let note): NoteRow(note: note, transcript: transcript)
                    }
                }
            } header: {
                if transcript.lines.contains(where: \.isStarred) {
                    Toggle("Marked lines only", isOn: $onlyStarred).tint(.marker).textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(transcript.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { menu(transcript) }
        .toolbar(.hidden, for: .tabBar)
        .safeAreaBar(edge: .bottom) { if player.isReady { PlayerBar(player: player) } }
        .task {
            if let audio = transcript.audio { player.load(model.transcripts.file(audio, of: id)) }
            if transcript.lines.contains(where: { $0.translation == nil }) { await translate(into: transcript.target, onlyMissing: true) }
        }
        .onDisappear { player.pause() }
        .sheet(item: $opened) { LineSheet(source: $0.text, translation: $0.translation, language: $0.language) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .questions: QuestionsView(transcript: transcript)
            case .export: ExportView(transcript: transcript)
            case .language:
                LanguagePicker(title: "Translate into", selection: Binding { transcript.target } set: { language in
                    if let language { Task { await translate(into: language, onlyMissing: false) } }
                }, allowsAutomatic: false)
            }
        }
        .alert("Rename", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Rename") { rename() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Folder", isPresented: $isChoosingFolder) {
            TextField("Name of the folder", text: $newName)
            Button("Move") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                model.transcripts.update(id) { $0.folder = name.isEmpty ? nil : name }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private enum Entry: Identifiable {
        case line(TranscriptLine), note(Transcript.Note)
        var id: UUID { switch self { case .line(let line): line.id; case .note(let note): note.id } }
        var time: TimeInterval { switch self { case .line(let line): line.start; case .note(let note): note.time } }
    }

    private func entries(of transcript: Transcript) -> [Entry] {
        let lines = transcript.lines.filter { !onlyStarred || $0.isStarred }.map(Entry.line)
        return (lines + transcript.notes.map(Entry.note)).sorted { $0.time < $1.time }
    }

    private func row(_ line: TranscriptLine, _ transcript: Transcript) -> some View {
        let isPlaying = player.isPlaying && line.start <= player.time && player.time < line.end
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button(Timecode.short(line.start)) { player.play(from: line.start) }
                    .monospacedDigit()
                    .disabled(!player.isReady)
                if let speaker = line.speaker {
                    Button(transcript.speakerNames[speaker] ?? String(localized: "Voice \(speaker)")) {
                        renamedSpeaker = speaker
                        newName = transcript.speakerNames[speaker] ?? ""
                        isRenaming = true
                    }
                    .fontWeight(.semibold)
                }
                Spacer()
                if line.isStarred { Image(systemName: "highlighter").accessibilityLabel("Marked") }
            }
            .font(.footnote).foregroundStyle(.secondary).buttonStyle(.borderless)
            Text(line.translation ?? line.text)
                .fontWeight(.medium)
                .foregroundStyle(isPlaying ? AnyShapeStyle(.onMarker) : AnyShapeStyle(.primary))
                .padding(.horizontal, isPlaying ? 4 : 0)
                .background(isPlaying ? AnyShapeStyle(.marker) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 4))
            if line.translation != nil { Text(line.text).font(.subheadline).foregroundStyle(.secondary) }
        }
        .contentShape(.rect)
        .onTapGesture { opened = line }
        .swipeActions(edge: .leading) {
            Button(line.isStarred ? "Remove the mark" : "Mark", systemImage: "highlighter") {
                model.transcripts.update(id) { transcript in
                    if let index = transcript.lines.firstIndex(where: { $0.id == line.id }) { transcript.lines[index].isStarred.toggle() }
                }
            }
            .tint(.gray)
        }
    }

    @ToolbarContentBuilder private func menu(_ transcript: Transcript) -> some ToolbarContent {
        ToolbarItem { Button("Ask", systemImage: "questionmark.bubble") { sheet = .questions } }
        ToolbarItem {
            Menu("More", systemImage: "ellipsis") {
                Button("Export", systemImage: "square.and.arrow.up") { sheet = .export }
                Button("Translate into another language", systemImage: "character.bubble") { sheet = .language }
                    .disabled(isTranslating)
                Divider()
                Button("Rename", systemImage: "pencil") {
                    renamedSpeaker = nil
                    newName = transcript.title
                    isRenaming = true
                }
                Button("Move to a folder", systemImage: "folder") {
                    newName = transcript.folder ?? ""
                    isChoosingFolder = true
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    model.transcripts.delete(id)
                    dismiss()
                }
            }
        }
    }

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        model.transcripts.update(id) { transcript in
            if let renamedSpeaker {
                transcript.speakerNames[renamedSpeaker] = name.isEmpty ? nil : name
            } else if !name.isEmpty {
                transcript.title = name
            }
        }
    }

    private func translate(into language: Language, onlyMissing: Bool) async {
        isTranslating = true
        defer { isTranslating = false }
        failure = nil
        do {
            try await TranscriptTranslator(center: model.center, library: model.transcripts, preferences: model.preferences)
                .translate(id, into: language, onlyMissing: onlyMissing)
        } catch {
            let problem = TranslationFailure(networkError: error)
            if problem != .cancelled { failure = problem }
        }
    }
}

private struct NoteRow: View {
    let note: Transcript.Note
    let transcript: Transcript
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(Timecode.short(note.time), systemImage: note.photo == nil ? "note.text" : "photo")
                .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            if !note.text.isEmpty { Text(note.text) }
            if let photo = note.photo,
               let image = UIImage(contentsOfFile: model.transcripts.file(photo, of: transcript.id).path(percentEncoded: false)) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxHeight: 240)
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                    .accessibilityLabel("Photo")
            }
        }
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) {
                model.transcripts.update(transcript.id) { $0.notes.removeAll { $0.id == note.id } }
            }
        }
    }
}

private struct SummarySection: View {
    let transcript: Transcript
    let onFailure: (TranslationFailure) -> Void
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var isWriting = false
    @State private var isOpen = false

    var body: some View {
        Section {
            if let summary = isWriting ? text : transcript.summary, !summary.isEmpty {
                DisclosureGroup("Summary", isExpanded: $isOpen) {
                    MarkdownText(summary)
                    HStack(spacing: 22) {
                        CopyButton(text: summary)
                        Button("Write again", systemImage: "arrow.clockwise") { Task { await write() } }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            } else {
                Button { Task { await write() } } label: {
                    HStack {
                        Label("Summarise", systemImage: "text.append")
                        if isWriting { Spacer(); ProgressView() }
                    }
                }
                .disabled(isWriting || transcript.lines.count < 3)
            }
        }
    }

    private func write() async {
        isWriting = true
        isOpen = true
        text = ""
        defer { isWriting = false }
        do {
            for try await piece in try await model.center.assistant().summary(of: transcript) { text += piece }
            let text = text
            model.transcripts.update(transcript.id) { $0.summary = text }
        } catch {
            onFailure(TranslationFailure(networkError: error))
        }
    }
}

/// Questions about what was said, answered from the transcript.
private struct QuestionsView: View {
    let transcript: Transcript
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var answers: [(question: String, answer: String)] = []
    @State private var question = ""
    @State private var isAnswering = false
    @State private var failure: TranslationFailure?
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(answers.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(answers[index].question).font(.headline)
                            if answers[index].answer.isEmpty { ProgressView() } else {
                                MarkdownText(answers[index].answer)
                            }
                        }
                    }
                    if let failure { FailureRow(failure: failure) }
                    if answers.isEmpty { suggestions }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.top, for: .alignment)
            .navigationTitle("Ask the transcript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .safeAreaBar(edge: .bottom) {
                HStack(spacing: 8) {
                    TextField("Your question", text: $question, axis: .vertical)
                        .lineLimit(1...4).focused($isTyping)
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 22))
                        .onSubmit { ask(question) }
                    Button("Ask", systemImage: "arrow.up") { ask(question) }
                        .labelStyle(.iconOnly).fontWeight(.bold)
                        .foregroundStyle(.onMarker)
                        .frame(width: 44, height: 44)
                        .background(.marker, in: .circle)
                        .disabled(question.isEmpty || isAnswering)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
            }
        }
        .onAppear { isTyping = true }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(
                [String(localized: "What was decided?"), String(localized: "What do I have to do, and by when?"),
                 String(localized: "Which names and numbers were mentioned?")], id: \.self
            ) { text in
                Button(text) { ask(text) }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.fill.tertiary, in: .capsule)
                    .buttonStyle(.plain)
            }
        }
    }

    private func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isAnswering else { return }
        question = ""
        isAnswering = true
        failure = nil
        answers.append((text, ""))
        let index = answers.count - 1
        Task {
            defer { isAnswering = false }
            do {
                for try await piece in try await model.center.assistant().answer(text, about: transcript.plainText()) {
                    answers[index].answer += piece
                }
            } catch {
                if answers[index].answer.isEmpty { answers.remove(at: index) }
                failure = TranslationFailure(networkError: error)
            }
        }
    }
}

private struct ExportView: View {
    let transcript: Transcript
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var format = TranscriptFormat.text
    @State private var content = TranscriptContent.both

    var body: some View {
        NavigationStack {
            Form {
                Picker("Format", selection: $format) {
                    Text("Text").tag(TranscriptFormat.text)
                    Text(verbatim: "Markdown").tag(TranscriptFormat.markdown)
                    Text("Subtitles (SRT)").tag(TranscriptFormat.srt)
                    Text("Subtitles (VTT)").tag(TranscriptFormat.vtt)
                    Text(verbatim: "JSON").tag(TranscriptFormat.json)
                }
                Picker("Content", selection: $content) {
                    Text("Both languages").tag(TranscriptContent.both)
                    Text("Original").tag(TranscriptContent.original)
                    Text("Translation").tag(TranscriptContent.translation)
                }
                if let audio = transcript.audio {
                    ShareLink("Share the recording", item: model.transcripts.file(audio, of: transcript.id))
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
            .actionBar {
                if let url = try? model.transcripts.export(transcript, as: format, content) {
                    ShareLink(item: url) { Text("Share") }.buttonStyle(.marker)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Plays a recording and says where it is, so the text can follow.
@Observable
final class RecordingPlayer {
    private(set) var time: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var isPlaying = false
    var rate: Float = 1 { didSet { player?.rate = rate } }
    var isReady: Bool { player != nil }

    private var player: AVAudioPlayer?
    @ObservationIgnored private var clock: Task<Void, Never>?

    func load(_ url: URL) {
        guard player == nil, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        player.enableRate = true
        self.player = player
        duration = player.duration
    }

    func toggle() { if isPlaying { pause() } else { play(from: time >= duration - 0.2 ? 0 : time) } }

    func play(from start: TimeInterval) {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.currentTime = start
        player.rate = rate
        player.play()
        isPlaying = true
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { return }
                time = player.currentTime
                if !player.isPlaying {
                    isPlaying = false
                    return
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }

    func seek(to time: TimeInterval) {
        player?.currentTime = time
        self.time = time
    }

    func pause() {
        player?.pause()
        isPlaying = false
        clock?.cancel()
    }
}

private struct PlayerBar: View {
    @Bindable var player: RecordingPlayer

    var body: some View {
        HStack(spacing: 14) {
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
                .labelStyle(.iconOnly).font(.title3)
                .foregroundStyle(.onMarker)
                .frame(width: 44, height: 44)
                .background(.marker, in: .circle)
            Slider(value: Binding { player.time } set: { player.seek(to: $0) }, in: 0...max(player.duration, 0.1))
                .tint(.primary)
                .accessibilityLabel("Position")
            Text(Timecode.short(player.duration - player.time)).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            Menu {
                Picker("Speed", selection: $player.rate) {
                    ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { Text(verbatim: "\($0.formatted())×").tag($0) }
                }
            } label: {
                Text(verbatim: "\(player.rate.formatted())×").font(.footnote.weight(.semibold)).frame(minWidth: 34, minHeight: 44)
            }
            .accessibilityLabel("Speed")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20).padding(.vertical, 8)
    }
}

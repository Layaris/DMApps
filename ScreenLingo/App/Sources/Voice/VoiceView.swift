import ScreenLingoCore
import ScreenLingoKit
import SwiftUI
import UniformTypeIdentifiers

struct VoiceView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [UUID] = []
    @State private var search = ""
    @State private var folder: String?
    @State private var isImporting = false
    @State private var problem: String?

    private var voice: VoiceSession { model.voice }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $path) {
            List {
                if search.isEmpty {
                    Section {
                        LanguageBar(
                            source: Binding { model.preferences.voice.source } set: {
                                if let language = $0 { model.preferences.voice.source = language }
                            },
                            target: $model.preferences.target, allowsAutomatic: false
                        )
                        .listRowInsets(.init())
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("Speech is transcribed on the iPhone. Choose the language you will hear.")
                    }
                    starts
                    options
                }
                transcripts
            }
            .listSectionSpacing(20)
            .navigationTitle("Voice")
            .toolbar { SettingsButton() }
            .searchable(text: $search, prompt: "Search what was said")
            .navigationDestination(for: UUID.self) { TranscriptView(id: $0) }
        }
        .fullScreenCover(isPresented: Binding { voice.isActive } set: { _ in }, onDismiss: showResult) {
            ListeningView().environment(model)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: Self.importable) { result in
            if let url = try? result.get() { open(url) }
        }
        .onChange(of: model.incoming, initial: true) { _, incoming in
            guard case .media(let url) = incoming else { return }
            model.incoming = nil
            open(url)
        }
        .alert(problem: Binding { voice.isActive ? nil : voice.problem ?? problem } set: { _ in
            voice.dismissProblem()
            problem = nil
        })
    }

    private static let importable: [UTType] = [.audio, .movie, .audiovisualContent]
        + ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }

    private var starts: some View {
        Section {
            start("Around me", "What people near the iPhone say", "mic") { model.startVoice(.captions) }
            start("From the phone", "Videos, calls and podcasts in other apps", "iphone.radiowaves.left.and.right") {
                model.startVoice(.phone)
            }
            NavigationLink {
                ConversationSetup()
            } label: {
                label("Conversation", "Two people, two languages", "person.2")
            }
            start("Recording or video", "From Files, subtitles included", "waveform.badge.plus") { isImporting = true }
        } header: {
            Text("Listen")
        }
    }

    private func start(
        _ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { label(title, detail, symbol).contentShape(.rect) }.buttonStyle(.plain)
    }

    private func label(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var options: some View {
        @Bindable var model = model
        return Section {
            Toggle("Tell voices apart", isOn: $model.preferences.voice.separatesSpeakers)
            Toggle("Read translations aloud", isOn: $model.preferences.voice.readsAloud)
            Toggle("Keep the recording", isOn: $model.preferences.voice.keepsRecording)
            Toggle("Show the original", isOn: $model.preferences.voice.showsOriginal)
        } header: {
            Text("While listening")
        } footer: {
            Text("Record other people only when they agree to it.")
        }
        .tint(.marker)
    }

    @ViewBuilder private var transcripts: some View {
        let library = model.transcripts
        let found = library.transcripts.filter { $0.matches(search) && (folder == nil || $0.folder == folder) }
        if !library.transcripts.isEmpty {
            Section {
                ForEach(found) { transcript in
                    NavigationLink(value: transcript.id) { TranscriptRow(transcript: transcript) }
                }
                .onDelete { offsets in offsets.map { found[$0].id }.forEach(library.delete) }
            } header: {
                HStack {
                    Text("Transcripts")
                    Spacer()
                    if !library.folders.isEmpty {
                        Picker("Folder", selection: $folder) {
                            Text("All folders").tag(String?.none)
                            ForEach(library.folders, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                        .labelsHidden()
                        .textCase(nil)
                    }
                }
            }
        }
        if !search.isEmpty, found.isEmpty {
            ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
        }
    }

    private func open(_ url: URL) {
        guard ["srt", "vtt"].contains(url.pathExtension.lowercased()) else {
            model.startVoice(.file(url))
            return
        }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let lines = (try? Data(contentsOf: url)).map { SubtitleParser.lines(from: TextDecoding.string(from: $0)) } ?? []
        guard !lines.isEmpty else {
            problem = String(localized: "There are no subtitles in this file.")
            return
        }
        let transcript = Transcript(
            title: url.deletingPathExtension().lastPathComponent, origin: .file, target: model.preferences.target, lines: lines
        )
        model.transcripts.save(transcript)
        path = [transcript.id]
    }

    /// Goes from the captions straight to what was written down.
    private func showResult() {
        if let transcript = voice.transcript, !transcript.lines.isEmpty { path = [transcript.id] }
    }
}

private struct TranscriptRow: View {
    let transcript: Transcript

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(transcript.title).lineLimit(1)
            Text(transcript.lines.first.map { $0.translation ?? $0.text } ?? "")
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 6) {
                Text(transcript.date, format: .dateTime.day().month().year())
                Text(verbatim: "· \(Timecode.short(transcript.duration))")
                if let folder = transcript.folder { Text(verbatim: "· \(folder)") }
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

/// Chooses the two languages before a conversation.
private struct ConversationSetup: View {
    @Environment(AppModel.self) private var model
    @State private var choosesPartner = false
    @State private var choosesOwn = false

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Button { choosesOwn = true } label: { LabeledContent("You speak", value: model.preferences.target.localName) }
                Button { choosesPartner = true } label: {
                    LabeledContent("The other person speaks", value: model.preferences.voice.partner.localName)
                }
            } footer: {
                Text("ScreenLingo listens to both languages and recognises who is speaking. In noisy places you can choose the side yourself.")
            }
            Section {
                Toggle("Read translations aloud", isOn: $model.preferences.voice.readsAloud).tint(.marker)
            } footer: {
                Text("With headphones only you hear the voice. Through the loudspeaker both of you do.")
            }
        }
        .buttonStyle(.plain)
        .navigationTitle("Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .actionBar {
            Button("Start the conversation") { model.startVoice(.conversation) }
                .buttonStyle(.marker)
                .disabled(model.preferences.target == model.preferences.voice.partner)
        }
        .sheet(isPresented: $choosesOwn) {
            LanguagePicker(
                title: "You speak", selection: Binding { model.preferences.target } set: { model.preferences.target = $0 ?? model.preferences.target },
                allowsAutomatic: false
            )
        }
        .sheet(isPresented: $choosesPartner) {
            LanguagePicker(
                title: "The other person speaks",
                selection: Binding { model.preferences.voice.partner } set: {
                    model.preferences.voice.partner = $0 ?? model.preferences.voice.partner
                },
                allowsAutomatic: false
            )
        }
    }
}

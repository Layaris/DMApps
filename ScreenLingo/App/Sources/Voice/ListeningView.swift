import ScreenLingoCore
import ScreenLingoKit
import PhotosUI
import SwiftUI

/// The captions while someone is speaking.
struct ListeningView: View {
    @Environment(AppModel.self) private var model
    @State private var isFaceToFace = false
    @State private var note = ""
    @State private var isWritingNote = false
    @State private var photo: PhotosPickerItem?
    @State private var isPickingPhoto = false
    @State private var opened: TranscriptLine?

    private var voice: VoiceSession { model.voice }

    var body: some View {
        NavigationStack {
            content
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { StatusLabel() }
                    if voice.mode == .conversation {
                        ToolbarItem {
                            Button("Face to face", systemImage: "arrow.up.arrow.down") {
                                withAnimation(.snappy) { isFaceToFace.toggle() }
                            }
                            .accessibilityAddTraits(isFaceToFace ? .isSelected : [])
                        }
                    }
                    if voice.keepsTranscript {
                        ToolbarItem {
                            Menu("Add", systemImage: "plus") {
                                Button("Note", systemImage: "note.text") { isWritingNote = true }
                                Button("Photo", systemImage: "photo") { isPickingPhoto = true }
                            }
                        }
                    }
                }
                .actionBar { controls }
        }
        .alert("Note", isPresented: $isWritingNote) {
            TextField("What do you want to remember?", text: $note)
            Button("Add") {
                if !note.isEmpty { voice.addNote(note) }
                note = ""
            }
            Button("Cancel", role: .cancel) { note = "" }
        }
        .photosPicker(isPresented: $isPickingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = PhotoPreparer().decode(data), let jpeg = PhotoPreparer.jpeg(image, longestSide: 2400)
                else { return }
                voice.addPhoto(jpeg)
            }
        }
        .sheet(item: $opened) { line in
            LineSheet(source: line.text, translation: line.translation, language: line.language)
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var content: some View {
        switch voice.phase {
        case .downloading(let progress):
            VStack(spacing: 14) {
                ProgressView(value: progress).frame(maxWidth: 240)
                Text("Downloading the language, only this once").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .starting:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        default:
            if isFaceToFace {
                VStack(spacing: 0) {
                    CaptionColumn(reader: 1, onOpen: { opened = $0 }).rotationEffect(.degrees(180))
                    Divider()
                    CaptionColumn(reader: 0, onOpen: { opened = $0 })
                }
            } else {
                CaptionColumn(reader: nil, onOpen: { opened = $0 })
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if voice.mode == .conversation {
                Picker("Who is speaking", selection: Binding { voice.lockedSide } set: { voice.lockedSide = $0 }) {
                    Text(voice.sides[0].localName).tag(Int?.some(0))
                    Text("Both").tag(Int?.none)
                    Text(voice.sides[1].localName).tag(Int?.some(1))
                }
                .pickerStyle(.segmented)
            }
            if case .file = voice.mode, let progress = voice.progress { ProgressView(value: progress).tint(.primary) }
            HStack(spacing: 10) {
                switch voice.phase {
                case .listening, .paused:
                    if voice.mode != .phone, !voice.mode.isFile {
                        Button(voice.phase == .paused ? "Resume" : "Pause") { voice.setPaused(voice.phase == .listening) }
                            .buttonStyle(.quiet)
                    }
                    Button("Finish") { voice.stop() }.buttonStyle(.marker)
                case .finishing: Button("Writing the last words…") {}.buttonStyle(.marker).disabled(true)
                default: Button("Cancel") { voice.stop() }.buttonStyle(.quiet)
                }
            }
        }
    }
}

extension VoiceSession.Mode {
    var isFile: Bool { if case .file = self { true } else { false } }
}

/// How long it has been listening, and how loud it is.
private struct StatusLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let voice = model.voice
        TimelineView(.periodic(from: .now, by: 0.15)) { _ in
            HStack(spacing: 8) {
                HStack(alignment: .center, spacing: 2.5) {
                    ForEach([0.55, 1, 0.7], id: \.self) { share in
                        Capsule()
                            .fill(voice.phase == .listening ? AnyShapeStyle(.marker) : AnyShapeStyle(.tertiary))
                            .frame(width: 4, height: 5 + 15 * CGFloat(voice.phase == .listening ? voice.level : 0) * share)
                    }
                }
                .frame(height: 20)
                .animation(.easeOut(duration: 0.15), value: voice.level)
                Text(voice.phase == .paused ? String(localized: "Paused") : Timecode.short(voice.time))
                    .font(.subheadline.weight(.medium)).monospacedDigit()
            }
            .padding(.horizontal, 6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The lines as one person reads them: their own language large, the other one small.
private struct CaptionColumn: View {
    @Environment(AppModel.self) private var model
    /// In a face-to-face conversation, whose half of the screen this is.
    let reader: Int?
    let onOpen: (TranscriptLine) -> Void

    var body: some View {
        let voice = model.voice
        let options = model.preferences.voice
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(voice.transcript?.lines ?? []) { line in
                    row(line, isDraft: false, options)
                        .contextMenu {
                            Button(line.isStarred ? "Remove the mark" : "Mark as important", systemImage: "highlighter") {
                                voice.toggleStar(line.id)
                            }
                            Button("Copy", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = [line.text, line.translation].compactMap(\.self).joined(separator: "\n")
                            }
                        }
                }
                if let line = voice.provisional { row(line, isDraft: true, options) }
                if let failure = voice.failure { FailureRow(failure: failure) }
                if voice.transcript?.lines.isEmpty ?? true, voice.provisional == nil {
                    Text("Listening…").font(.title2).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
    }

    private func row(_ line: TranscriptLine, isDraft: Bool, _ options: Preferences.Voice) -> some View {
        // In the other person's half, their own words need no translation.
        let isOwn = reader.map { line.speaker == $0 + 1 } ?? false
        let main = isOwn ? line.text : line.translation ?? line.text
        let small = isOwn ? line.translation : line.translation == nil ? nil : line.text
        return VStack(alignment: .leading, spacing: 4) {
            if let speaker = line.speaker, reader == nil {
                Text(speakerName(speaker)).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(main)
                .font(.system(size: 24 * options.textScale, weight: .semibold))
                .foregroundStyle(isDraft ? .secondary : .primary)
                .background(alignment: .leading) {
                    if line.isStarred { Rectangle().fill(.marker).frame(width: 4).offset(x: -12) }
                }
            if let small, options.showsOriginal {
                Text(small).font(.system(size: 16 * options.textScale)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture { if !isDraft { onOpen(line) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func speakerName(_ speaker: Int) -> String {
        model.voice.mode == .conversation
            ? model.voice.sides[speaker - 1].localName : String(localized: "Voice \(speaker)")
    }
}

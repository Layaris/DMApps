import ScreenLingoCore
import ScreenLingoKit
import SwiftUI
import UniformTypeIdentifiers

/// Names and terms that keep one translation, each list with the story it belongs to.
struct GlossariesView: View {
    @Environment(AppModel.self) private var model
    @State private var opened: UUID?

    var body: some View {
        @Bindable var model = model
        List {
            if !model.preferences.glossaries.isEmpty {
                Section {
                    Picker("In use", selection: $model.preferences.activeGlossary) {
                        Text("None").tag(UUID?.none)
                        ForEach(model.preferences.glossaries) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
                Section {
                    ForEach(model.preferences.glossaries) { glossary in
                        Button { opened = glossary.id } label: {
                            HStack {
                                Text(glossary.name)
                                Spacer()
                                Text("^[\(glossary.glossary.entries.count) term](inflect: true)").foregroundStyle(.secondary)
                                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        let removed = offsets.map { model.preferences.glossaries[$0].id }
                        model.preferences.glossaries.remove(atOffsets: offsets)
                        if let active = model.preferences.activeGlossary, removed.contains(active) {
                            model.preferences.activeGlossary = nil
                        }
                    }
                }
            }
        }
        .overlay {
            if model.preferences.glossaries.isEmpty {
                ContentUnavailableView {
                    Label("Names stay the same", systemImage: "character.book.closed")
                } description: {
                    Text("Write how the names in a novel, a series or your work are translated. Every engine then uses them.")
                } actions: {
                    Button("Add a list", action: add).buttonStyle(.quiet).fixedSize()
                }
            }
        }
        .navigationTitle("Names and stories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Add a list", systemImage: "plus", action: add) }
        .navigationDestination(item: $opened) { GlossaryEditor(id: $0) }
    }

    private func add() {
        let glossary = NamedGlossary(name: String(localized: "New list"))
        model.preferences.glossaries.append(glossary)
        if model.preferences.activeGlossary == nil { model.preferences.activeGlossary = glossary.id }
        opened = glossary.id
    }
}

private struct GlossaryEditor: View {
    let id: UUID
    @Environment(AppModel.self) private var model
    @State private var draft: NamedGlossary?
    @State private var isImporting = false

    var body: some View {
        Form {
            if let draft = Binding($draft) {
                Section("Name") { TextField("Name", text: draft.name) }
                Section {
                    TextField("Who is who, and what it is about", text: draft.story, axis: .vertical).lineLimit(3...10)
                } header: {
                    Text("Story")
                } footer: {
                    Text("Language models read this before translating. It helps with who is speaking and how people address each other.")
                }
                Section("Terms") {
                    ForEach(draft.glossary.entries) { $entry in
                        HStack(spacing: 10) {
                            TextField("Original", text: $entry.source)
                            Image(systemName: "arrow.right").font(.footnote).foregroundStyle(.tertiary).accessibilityHidden(true)
                            TextField("Translation", text: $entry.target)
                        }
                    }
                    .onDelete { draft.glossary.entries.wrappedValue.remove(atOffsets: $0) }
                    Button("Add a term") { draft.glossary.entries.wrappedValue.append(.init(source: "", target: "")) }
                }
                Section {
                    Button("Import from a file") { isImporting = true }
                    ShareLink("Export", item: draft.wrappedValue.glossary.plainText)
                        .disabled(draft.wrappedValue.glossary.isEmpty)
                } footer: {
                    Text("One term per line: the original, a comma, the translation.")
                }
            }
        }
        .autocorrectionDisabled()
        .navigationTitle(draft?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { draft = model.preferences.glossaries.first { $0.id == id } }
        // Saved on the way out: every change of a glossary starts translations over.
        .onDisappear(perform: save)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.plainText, .commaSeparatedText, .tabSeparatedText]) { result in
            guard let url = try? result.get() else { return }
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            draft?.glossary.entries += Glossary.parse(TextDecoding.string(from: data)).entries
        }
    }

    private func save() {
        guard var draft, let index = model.preferences.glossaries.firstIndex(where: { $0.id == id }) else { return }
        draft.glossary.entries.removeAll { $0.source.isEmpty || $0.target.isEmpty }
        if draft.name.isEmpty { draft.name = String(localized: "New list") }
        model.preferences.glossaries[index] = draft
    }
}

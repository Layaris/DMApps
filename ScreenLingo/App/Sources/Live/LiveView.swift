import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct LiveView: View {
    @Environment(AppModel.self) private var model
    @State private var isChoosingArea = false
    @State private var opened: WindowContent.Line?

    private var live: LiveSession { model.live }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 12) {
                        WindowPreview()
                        LanguageBar(
                            source: $model.preferences.source, target: $model.preferences.target, detected: live.detected
                        )
                    }
                    .listRowInsets(.init())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                if let failure = live.failure { Section { FailureRow(failure: failure) } }
                if let address = live.address { AddressSection(address: address) }
                if live.isActive, !live.lines.isEmpty { onScreen }
                scope
                appearance
            }
            .listSectionSpacing(20)
            .navigationTitle("Screen")
            .toolbar { SettingsButton() }
            .actionBar { actions }
            .alert(problem: Binding { live.problem } set: { _ in live.dismissProblem() })
            .sheet(isPresented: $isChoosingArea) { AreaPicker(area: $model.preferences.live.area) }
            .sheet(item: $opened) { line in
                LineSheet(source: line.source, translation: line.translation, language: model.preferences.source ?? live.detected)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch live.phase {
        case .idle:
            Button("Start translating") { model.startLive() }.buttonStyle(.marker)
        case .starting:
            Button("Waiting for your permission…") {}.buttonStyle(.marker).disabled(true)
        case .running, .paused:
            Button(live.phase == .paused ? "Resume" : "Pause") { live.setPaused(live.phase == .running) }
                .buttonStyle(.quiet)
            Button("Stop") { live.stop() }.buttonStyle(.marker)
        }
    }

    // MARK: Sections

    private var onScreen: some View {
        Section("On screen now") {
            ForEach(live.lines, id: \.id) { line in
                Button { opened = line } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.translation ?? line.source)
                            .foregroundStyle(line.translation == nil ? .secondary : .primary)
                        if line.translation != nil {
                            Text(line.source).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var scope: some View {
        Section {
            ForEach(Preferences.LiveScope.allCases) { scope in
                let isSelected = model.preferences.live.scope == scope
                Button { model.preferences.live.scope = scope } label: {
                    HStack(spacing: 14) {
                        Image(systemName: scope.symbol)
                            .font(.body)
                            .frame(width: 26)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(scope.title)
                            Text(scope.explanation).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if isSelected { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            if model.preferences.live.scope == .fixedArea {
                Button("Change the area") { isChoosingArea = true }.fontWeight(.medium)
            }
        } header: {
            Text("What to translate")
        }
    }

    @ViewBuilder private var appearance: some View {
        @Bindable var model = model
        if model.preferences.live.scope != .network {
            Section {
                Picker("Shows", selection: $model.preferences.live.content) {
                    Text("Text").tag(Preferences.WindowContent.lines)
                    Text("Screen with translation").tag(Preferences.WindowContent.picture)
                }
                Picker("Shape", selection: $model.preferences.live.shape) {
                    Text("Wide").tag(Preferences.WindowShape.wide)
                    Text("Square").tag(Preferences.WindowShape.square)
                    Text("Tall").tag(Preferences.WindowShape.tall)
                }
                Picker("Colours", selection: $model.preferences.live.theme) {
                    Text("Dark").tag(Preferences.WindowTheme.ink)
                    Text("Light").tag(Preferences.WindowTheme.paper)
                    Text("High contrast").tag(Preferences.WindowTheme.contrast)
                }
                SizeSlider(
                    title: model.preferences.live.content == .lines ? "Text size" : "Magnification",
                    value: $model.preferences.live.textScale,
                    range: model.preferences.live.content == .lines ? 0.7...2 : 1...3
                )
                if model.preferences.live.content == .lines {
                    Toggle("Show the original", isOn: $model.preferences.live.showsOriginal).tint(.marker)
                }
            } header: {
                Text("Window")
            } footer: {
                Text("Pinch the window to resize it. The skip buttons turn its pages, and pause stops the translation.")
            }
        }
    }
}

extension Preferences.LiveScope {
    var title: LocalizedStringKey {
        switch self {
        case .wholeScreen: "Whole screen"
        case .nearWindow: "Next to the window"
        case .fixedArea: "Fixed area"
        case .clipboard: "Copied text only"
        case .network: "On another device"
        }
    }

    var explanation: LocalizedStringKey {
        switch self {
        case .wholeScreen: "Everything there is to read"
        case .nearWindow: "Move the window to what you want to read"
        case .fixedArea: "One part of the screen, such as subtitles"
        case .clipboard: "Nothing is captured, you decide what to copy"
        case .network: "In the browser of a tablet or computer on the same Wi-Fi"
        }
    }

    var symbol: String {
        switch self {
        case .wholeScreen: "iphone"
        case .nearWindow: "pip"
        case .fixedArea: "rectangle.dashed"
        case .clipboard: "doc.on.clipboard"
        case .network: "laptopcomputer.and.iphone"
        }
    }
}

struct SizeSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        LabeledContent(title) {
            Slider(value: $value, in: range, step: 0.1) {
                Text(title)
            } minimumValueLabel: {
                Text(verbatim: "A").font(.footnote)
            } maximumValueLabel: {
                Text(verbatim: "A").font(.title3)
            }
            .frame(maxWidth: 220)
            .accessibilityValue(Text(value, format: .percent.precision(.fractionLength(0))))
        }
    }
}

/// The floating window as it will look, or as it looks right now.
private struct WindowPreview: View {
    @Environment(AppModel.self) private var model
    @State private var sample: CGImage?

    var body: some View {
        let style = WindowStyle(model.preferences.live)
        let isLive = model.live.isActive && model.live.preview != nil
        ZStack {
            if let image = isLive ? model.live.preview : sample {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Color(style.background)
            }
        }
        .aspectRatio(style.size.width / style.size.height, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
        .frame(maxHeight: 260)
        .frame(maxWidth: .infinity)
        .task(id: SampleKey(style: style, target: model.preferences.target)) { await drawSample(style) }
        .accessibilityElement()
        .accessibilityLabel(isLive ? "The floating window" : "Preview of the floating window")
    }

    private struct SampleKey: Equatable { var style: WindowStyle; var target: Language }

    /// The same painter that draws the real window draws the example, so the two cannot differ.
    private func drawSample(_ style: WindowStyle) async {
        let source = model.preferences.target.base == "ja" ? "The last train leaves at 11:40." : "終電は23時40分に出ます。"
        let lines = [WindowContent.Line(id: 0, source: source, translation: String(localized: "The last train leaves at 11:40 pm."))]
        sample = await WindowPainter.image(of: WindowContent(body: .lines(lines, followsEnd: false)), style: style)
    }
}

/// Where to look on the other device.
private struct AddressSection: View {
    let address: URL

    var body: some View {
        Section {
            HStack(spacing: 18) {
                if let code = QRCode.image(for: address.absoluteString) {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none).resizable()
                        .frame(width: 112, height: 112)
                        .padding(8)
                        .background(.white, in: .rect(cornerRadius: 12))
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(address.absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                    ShareLink(item: address) { Text("Send the address").underline() }
                        .font(.subheadline.weight(.medium))
                }
            }
        } header: {
            Text("Open this address on the other device")
        } footer: {
            Text("Keep ScreenLingo running. Only devices on the same Wi-Fi that know the address can see the translations.")
        }
    }
}

/// One text from the screen with everything there is to do with it.
struct LineSheet: View {
    let source: String
    let translation: String?
    let language: Language?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let translation {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(translation).font(.title2.weight(.semibold)).textSelection(.enabled)
                                .written(in: model.preferences.target)
                            HStack(spacing: 20) {
                                SpeakButton(text: translation, language: model.preferences.target)
                                CopyButton(text: translation)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        TappableText(text: source, language: language).font(.title3)
                        HStack(spacing: 20) {
                            if let language { SpeakButton(text: source, language: language) }
                            CopyButton(text: source)
                        }
                    }
                    Text("Tap a word to see what it means here.").font(.footnote).foregroundStyle(.secondary)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct CopyButton: View {
    let text: String
    @State private var hasCopied = false

    var body: some View {
        Button(hasCopied ? "Copied" : "Copy", systemImage: hasCopied ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = text
            hasCopied = true
        }
        .contentTransition(.symbolEffect(.replace))
        .sensoryFeedback(.success, trigger: hasCopied) { _, new in new }
        .task(id: hasCopied) {
            guard hasCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            hasCopied = false
        }
    }
}

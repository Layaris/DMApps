import ActivityKit
import AppIntents
import ScreenLingoKit
import SwiftUI
import WidgetKit

@main
struct ScreenLingoWidgets: WidgetBundle {
    var body: some Widget {
        ActionsWidget()
        StartWidget()
        ScreenControl()
        CaptionsControl()
        PhotoControl()
        CaptionsLiveActivity()
    }
}

private let marker = Color(red: 1, green: 214 / 255, blue: 10 / 255)

private struct Moment: TimelineEntry { let date = Date.now }

/// The widgets are buttons: there is nothing in them that changes with time.
private struct Still: TimelineProvider {
    func placeholder(in context: Context) -> Moment { Moment() }
    func getSnapshot(in context: Context, completion: @escaping (Moment) -> Void) { completion(Moment()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Moment>) -> Void) {
        completion(Timeline(entries: [Moment()], policy: .never))
    }
}

// MARK: Home and lock screen

struct ActionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "actions", provider: Still()) { _ in
            HStack(spacing: 8) {
                action("Screen", "pip", StartScreenIntent(), isMain: true)
                action("Photo", "camera", TakePhotoIntent())
                action("Captions", "captions.bubble", StartCaptionsIntent())
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Actions")
        .description("Screen, photo and captions, one tap away.")
        .supportedFamilies([.systemMedium])
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, _ intent: some AppIntent, isMain: Bool = false) -> some View {
        Button(intent: intent) {
            VStack(alignment: .leading) {
                Image(systemName: symbol).font(.title2.weight(.medium))
                Spacer()
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .foregroundStyle(isMain ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
            .background(isMain ? AnyShapeStyle(marker) : AnyShapeStyle(.fill.tertiary), in: .rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct StartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "start", provider: Still()) { _ in StartWidgetView() }
            .configurationDisplayName("Translate the screen")
            .description("Starts the floating window.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct StartWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Button(intent: StartScreenIntent()) {
            if family == .accessoryCircular {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: "pip").font(.title2.weight(.medium))
                }
            } else {
                VStack(alignment: .leading) {
                    Image(systemName: "pip").font(.largeTitle.weight(.medium))
                    Spacer()
                    Text("Translate the screen").font(.headline).multilineTextAlignment(.leading)
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .containerBackground(marker, for: .widget)
    }
}

// MARK: Control Centre

struct ScreenControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.screenlingo.control.screen") {
            ControlWidgetButton(action: StartScreenIntent()) { Label("Translate the screen", systemImage: "pip") }
        }
        .displayName("Translate the screen")
    }
}

struct CaptionsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.screenlingo.control.captions") {
            ControlWidgetButton(action: StartCaptionsIntent()) { Label("Captions", systemImage: "captions.bubble") }
        }
        .displayName("Translated captions")
    }
}

struct PhotoControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "app.screenlingo.control.photo") {
            ControlWidgetButton(action: TakePhotoIntent()) { Label("Photograph and translate", systemImage: "camera") }
        }
        .displayName("Photograph and translate")
    }
}

// MARK: Captions

struct CaptionsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CaptionsActivity.self) { context in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(context.attributes.languages)
                    Spacer()
                    status(context)
                }
                .font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                Text(context.state.text.isEmpty ? String(localized: "Listening…") : context.state.text)
                    .font(.title3.weight(.semibold)).lineLimit(4).truncationMode(.head)
                if !context.state.source.isEmpty {
                    Text(context.state.source).font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .widgetURL(URL(string: "screenlingo://voice"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.attributes.languages).font(.footnote).foregroundStyle(.secondary) }
                DynamicIslandExpandedRegion(.trailing) { status(context).font(.footnote).foregroundStyle(.secondary) }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.text.isEmpty ? String(localized: "Listening…") : context.state.text)
                        .font(.headline).lineLimit(3).truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "captions.bubble").foregroundStyle(marker)
            } compactTrailing: {
                status(context).monospacedDigit().frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "captions.bubble").foregroundStyle(marker)
            }
            .widgetURL(URL(string: "screenlingo://voice"))
            .keylineTint(marker)
        }
    }

    @ViewBuilder private func status(_ context: ActivityViewContext<CaptionsActivity>) -> some View {
        if context.state.isPaused {
            Text("Paused")
        } else {
            Text(context.attributes.startDate, style: .timer).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}

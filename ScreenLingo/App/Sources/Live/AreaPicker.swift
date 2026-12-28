import SwiftUI

/// Chooses the part of the screen to read, on an outline of the screen.
struct AreaPicker: View {
    @Binding var area: CGRect
    @Environment(\.dismiss) private var dismiss
    @State private var isLandscape = false
    @State private var dragged: (edge: Edge, start: CGRect)?

    private enum Edge { case top, bottom, whole }

    private static let presets: [(LocalizedStringKey, CGRect)] = [
        ("Subtitles", CGRect(x: 0, y: 0.66, width: 1, height: 0.26)),
        ("Top half", CGRect(x: 0, y: 0.05, width: 1, height: 0.45)),
        ("Middle", CGRect(x: 0, y: 0.3, width: 1, height: 0.4)),
        ("Bottom half", CGRect(x: 0, y: 0.5, width: 1, height: 0.45)),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                GeometryReader { proxy in screen(in: proxy.size) }
                Picker("Orientation", selection: $isLandscape) {
                    Text("Upright").tag(false)
                    Text("Sideways").tag(true)
                }
                .pickerStyle(.segmented)
                HStack(spacing: 8) {
                    ForEach(Self.presets.indices, id: \.self) { index in
                        Button(Self.presets[index].0) {
                            withAnimation(.snappy) { area = Self.presets[index].1 }
                        }
                        .font(.footnote.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            area == Self.presets[index].1 ? AnyShapeStyle(.marker) : AnyShapeStyle(.fill.tertiary), in: .capsule
                        )
                        .foregroundStyle(area == Self.presets[index].1 ? AnyShapeStyle(.onMarker) : AnyShapeStyle(.primary))
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .navigationTitle("Fixed area")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .interactiveDismissDisabled()
    }

    private func screen(in space: CGSize) -> some View {
        let ratio: CGFloat = isLandscape ? 19.5 / 9 : 9 / 19.5
        let width = min(space.width, space.height * ratio)
        let size = CGSize(width: width, height: width / ratio)
        let frame = CGRect(
            x: area.minX * size.width, y: area.minY * size.height,
            width: area.width * size.width, height: area.height * size.height
        )
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.fill.tertiary)
            Rectangle()
                .fill(.marker.opacity(0.35))
                .overlay(alignment: .top) { handle(.top, size) }
                .overlay(alignment: .bottom) { handle(.bottom, size) }
                .frame(width: frame.width, height: frame.height)
                .contentShape(.rect)
                .gesture(drag(.whole, size))
                .offset(x: frame.minX, y: frame.minY)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.separator, lineWidth: 1) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel("Area to read")
        .accessibilityValue(Text("From \(percent(area.minY)) to \(percent(area.maxY)) of the height"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.05 : -0.05
            area.origin.y = min(max(0, area.minY + step), 1 - area.height)
        }
    }

    private func percent(_ value: CGFloat) -> String { Double(value).formatted(.percent.precision(.fractionLength(0))) }

    private func handle(_ edge: Edge, _ size: CGSize) -> some View {
        Rectangle().fill(.marker).frame(height: 3)
            .overlay { Capsule().fill(.marker).frame(width: 44, height: 10) }
            .frame(height: 36)
            .contentShape(.rect)
            .gesture(drag(edge, size))
            .offset(y: edge == .top ? -18 : 18)
    }

    private func drag(_ edge: Edge, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                let start = dragged?.start ?? area
                if dragged == nil { dragged = (edge, start) }
                let move = value.translation.height / size.height
                let least: CGFloat = 0.08
                var new = start
                switch edge {
                case .whole: new.origin.y = min(max(0, start.minY + move), 1 - start.height)
                case .top:
                    let top = min(max(0, start.minY + move), start.maxY - least)
                    new = CGRect(x: start.minX, y: top, width: start.width, height: start.maxY - top)
                case .bottom:
                    new.size.height = min(max(least, start.height + move), 1 - start.minY)
                }
                area = new
            }
            .onEnded { _ in dragged = nil }
    }
}

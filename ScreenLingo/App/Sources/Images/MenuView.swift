import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

/// A restaurant menu to order from: dishes explained, prices converted, and a card for the staff.
struct MenuView: View {
    let document: ImageDocument

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rates: ExchangeRates?
    @State private var isShowingOrder = false

    var body: some View {
        NavigationStack {
            Group {
                if let menu = document.record.menu {
                    list(menu)
                } else if document.isReadingMenu {
                    ProgressView("Reading the menu…")
                } else if let failure = document.failure {
                    VStack(spacing: 20) {
                        FailureRow(failure: failure)
                        Button("Try again") { Task { await document.readMenu() } }.buttonStyle(.quiet)
                    }
                    .padding(20)
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .navigationTitle("Menu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
        .task { await document.readMenu() }
        .task { rates = await RateStore.current() }
    }

    private func list(_ menu: RestaurantMenu) -> some View {
        List {
            ForEach(menu.sections) { section in
                Section(section.name) {
                    ForEach(section.dishes) { dish in
                        DishRow(
                            dish: dish, price: price(dish.price, in: menu), quantity: document.record.order.quantity(dish)
                        ) { change in
                            var order = document.record.order
                            order.change(dish, by: change)
                            document.setOrder(order)
                        }
                    }
                }
            }
            Section {} footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Allergens come from the menu and from what the dish usually contains. If you have an allergy, always ask the staff.")
                    if let rates, menu.currency != nil, menu.currency != model.preferences.homeCurrency {
                        Text("Exchange rates of the European Central Bank, \(rates.date).")
                    }
                }
            }
        }
        .actionBar {
            if !document.record.order.isEmpty {
                Button { isShowingOrder = true } label: {
                    HStack {
                        Text("Show the order")
                        Spacer()
                        Text(price(document.record.order.total(in: menu), in: menu)?.main ?? "").monospacedDigit()
                    }
                }
                .buttonStyle(.marker)
            }
        }
        .animation(.snappy, value: document.record.order.isEmpty)
        .fullScreenCover(isPresented: $isShowingOrder) { OrderCard(menu: menu, order: document.record.order) }
    }

    struct Price { var main: String; var converted: String? }

    private func price(_ amount: Double?, in menu: RestaurantMenu) -> Price? {
        guard let amount else { return nil }
        guard let currency = menu.currency else { return Price(main: amount.formatted(), converted: nil) }
        let home = model.preferences.homeCurrency
        let converted = currency == home ? nil : rates?.convert(amount, from: currency, to: home)
        return Price(
            main: amount.formatted(.currency(code: currency).presentation(.narrow)),
            converted: converted?.formatted(.currency(code: home).presentation(.narrow))
        )
    }
}

private struct DishRow: View {
    let dish: RestaurantMenu.Dish
    let price: MenuView.Price?
    let quantity: Int
    let onChange: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(dish.name).fontWeight(.semibold)
                Spacer()
                if let price {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(price.converted ?? price.main)
                        if price.converted != nil { Text(price.main).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .monospacedDigit()
                }
            }
            if !dish.description.isEmpty { Text(dish.description).font(.subheadline).foregroundStyle(.secondary) }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(dish.original).font(.footnote).foregroundStyle(.secondary)
                    if !dish.allergens.isEmpty {
                        Text("Contains \(dish.allergens.formatted(.list(type: .and)))").font(.footnote.weight(.medium))
                    }
                }
                Spacer()
                stepper
            }
        }
        .padding(.vertical, 4)
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            if quantity > 0 {
                Button("Remove one", systemImage: "minus") { onChange(-1) }.frame(width: 44, height: 36)
                Text(quantity, format: .number).fontWeight(.semibold).monospacedDigit().frame(minWidth: 20)
            }
            Button("Add one", systemImage: "plus") { onChange(1) }.frame(width: 44, height: 36)
        }
        .labelStyle(.iconOnly)
        .foregroundStyle(quantity > 0 ? AnyShapeStyle(.onMarker) : AnyShapeStyle(.primary))
        .background(quantity > 0 ? AnyShapeStyle(.marker) : AnyShapeStyle(.fill.tertiary), in: .capsule)
        .buttonStyle(.borderless)
        .sensoryFeedback(.selection, trigger: quantity)
    }
}

/// The order in the language of the restaurant, large enough to be read across a counter.
private struct OrderCard: View {
    let menu: RestaurantMenu
    let order: Order
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(menu.dishes.filter { order.quantity($0) > 0 }) { dish in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(order.quantity(dish), format: .number)
                                .monospacedDigit()
                                .foregroundStyle(.onMarker)
                                .frame(minWidth: 44)
                                .padding(.vertical, 4)
                                .background(.marker, in: .rect(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dish.original).written(in: menu.language)
                                Text(dish.name).font(.body).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .font(.title.weight(.semibold))
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
            }
        }
    }
}

/// Exchange rates, asked for once a day.
nonisolated enum RateStore {
    private static var file: URL { SharedContainer.folder.appending(path: "rates.json") }

    static func current() async -> ExchangeRates? {
        let stored = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ExchangeRates.self, from: $0) }
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            .map { -$0.timeIntervalSinceNow } ?? .infinity
        if let stored, age < 12 * 3600 { return stored }
        guard let fresh = try? await ExchangeRates.download() else { return stored }
        try? FileManager.default.createDirectory(at: SharedContainer.folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(fresh).write(to: file, options: .atomic)
        return fresh
    }
}

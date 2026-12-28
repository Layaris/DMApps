import ScreenLingoCore
import ScreenLingoKit
import SwiftUI

struct UsageView: View {
    @Environment(AppModel.self) private var model
    @State private var ledger = UsageLedger()

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text(ledger.cost, format: .currency(code: "USD").precision(.fractionLength(2...4)))
                        .font(.system(.largeTitle, weight: .bold)).monospacedDigit()
                    if let limit = model.preferences.monthlyLimit, limit > 0 {
                        ProgressView(value: min(ledger.cost / limit, 1)).tint(.primary)
                        Text("of \(limit, format: .currency(code: "USD").precision(.fractionLength(0))) this month")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("this month").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            } footer: {
                Text("An estimate from the prices of the providers. Their own console has the exact figure.")
            }
            Section {
                Toggle("Monthly limit", isOn: Binding { model.preferences.monthlyLimit != nil } set: {
                    model.preferences.monthlyLimit = $0 ? 20 : nil
                })
                .tint(.marker)
                if let limit = model.preferences.monthlyLimit {
                    Stepper(value: Binding { limit } set: { model.preferences.monthlyLimit = $0 }, in: 1...500, step: limit < 10 ? 1 : 5) {
                        Text(limit, format: .currency(code: "USD").precision(.fractionLength(0))).monospacedDigit()
                    }
                }
            } footer: {
                Text("At the limit ScreenLingo goes on with Apple Translate, which is free.")
            }
            if !ledger.usage.isEmpty {
                Section("By engine") {
                    ForEach(ledger.usage.sorted { $0.key < $1.key }, id: \.key) { name, usage in
                        LabeledContent(name) {
                            if usage.characters > 0 {
                                Text("\(usage.characters) characters")
                            } else {
                                Text("\(usage.inputTokens + usage.cachedInputTokens + usage.cacheWriteTokens + usage.outputTokens) tokens")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Spending")
        .task {
            // Extensions spend too, in processes of their own: the stored ledger has everything.
            ledger = TranslationCenter.storedLedger()
            ledger.startNewMonthIfNeeded()
        }
    }
}

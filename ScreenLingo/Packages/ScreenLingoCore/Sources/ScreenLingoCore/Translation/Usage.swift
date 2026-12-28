import Foundation

public struct Usage: Sendable, Hashable, Codable {
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var cacheWriteTokens: Int
    public var outputTokens: Int
    public var characters: Int

    public init(
        inputTokens: Int = 0, cachedInputTokens: Int = 0, cacheWriteTokens: Int = 0,
        outputTokens: Int = 0, characters: Int = 0
    ) {
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.outputTokens = outputTokens
        self.characters = characters
    }

    public static func + (a: Usage, b: Usage) -> Usage {
        Usage(
            inputTokens: a.inputTokens + b.inputTokens,
            cachedInputTokens: a.cachedInputTokens + b.cachedInputTokens,
            cacheWriteTokens: a.cacheWriteTokens + b.cacheWriteTokens,
            outputTokens: a.outputTokens + b.outputTokens,
            characters: a.characters + b.characters
        )
    }
}

/// Prices in US dollars per million units.
public struct Price: Sendable, Hashable, Codable {
    public var input: Double
    public var cachedInput: Double
    public var cacheWrite: Double
    public var output: Double
    public var characters: Double

    public init(
        input: Double = 0, cachedInput: Double = 0, cacheWrite: Double = 0, output: Double = 0,
        characters: Double = 0
    ) {
        self.input = input
        self.cachedInput = cachedInput
        self.cacheWrite = cacheWrite
        self.output = output
        self.characters = characters
    }

    public func cost(of usage: Usage) -> Double {
        (Double(usage.inputTokens) * input + Double(usage.cachedInputTokens) * cachedInput
            + Double(usage.cacheWriteTokens) * cacheWrite + Double(usage.outputTokens) * output
            + Double(usage.characters) * characters) / 1_000_000
    }
}

/// What the paid engines cost this month, estimated from the usage they report.
public struct UsageLedger: Sendable, Equatable, Codable {
    public private(set) var month: String
    public private(set) var usage: [String: Usage]
    public private(set) var cost: Double
    public private(set) var requests: Int

    public init(now: Date = Date()) {
        month = Self.month(of: now)
        usage = [:]
        cost = 0
        requests = 0
    }

    public mutating func add(_ usage: Usage, price: Price, model: String, now: Date = Date()) {
        startNewMonthIfNeeded(now)
        self.usage[model] = (self.usage[model] ?? Usage()) + usage
        cost += price.cost(of: usage)
        requests += 1
    }

    public mutating func startNewMonthIfNeeded(_ now: Date = Date()) {
        if Self.month(of: now) != month { self = UsageLedger(now: now) }
    }

    private static func month(of date: Date) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }
}

/// Shares one ledger between the engines and stops paid requests at the monthly limit.
public actor UsageMeter {
    public private(set) var ledger: UsageLedger
    private var limit: Double?
    private let onChange: @Sendable (UsageLedger) -> Void

    public init(
        ledger: UsageLedger = UsageLedger(), limit: Double? = nil,
        onChange: @escaping @Sendable (UsageLedger) -> Void = { _ in }
    ) {
        self.ledger = ledger
        self.limit = limit
        self.onChange = onChange
    }

    /// In US dollars; `nil` removes the limit.
    public func setLimit(_ limit: Double?) {
        self.limit = limit
    }

    public func checkBudget() throws {
        ledger.startNewMonthIfNeeded()
        if let limit, ledger.cost >= limit { throw TranslationFailure.budgetReached }
    }

    public func record(_ usage: Usage, price: Price, model: String) {
        ledger.add(usage, price: price, model: model)
        onChange(ledger)
    }
}

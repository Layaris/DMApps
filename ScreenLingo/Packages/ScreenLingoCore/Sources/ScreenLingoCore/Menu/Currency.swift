import Foundation

/// An amount as printed on a menu or a label.
public struct PriceTag: Sendable, Hashable, Codable {
    public var amount: Double
    /// ISO 4217 code, when the text names the currency.
    public var currency: String?

    public init(amount: Double, currency: String? = nil) {
        self.amount = amount
        self.currency = currency
    }

    private static let symbols: [(mark: String, code: String)] = [
        ("HK$", "HKD"), ("NT$", "TWD"), ("S$", "SGD"), ("A$", "AUD"), ("C$", "CAD"), ("R$", "BRL"),
        ("US$", "USD"), ("€", "EUR"), ("£", "GBP"), ("₩", "KRW"), ("원", "KRW"), ("円", "JPY"),
        ("元", "CNY"), ("฿", "THB"), ("บาท", "THB"), ("₫", "VND"), ("₹", "INR"), ("₺", "TRY"),
        ("₽", "RUB"), ("₱", "PHP"), ("zł", "PLN"), ("Kč", "CZK"), ("Ft", "HUF"), ("Rp", "IDR"),
        ("RM", "MYR"), ("CHF", "CHF"), ("¥", "JPY"), ("￥", "JPY"), ("$", "USD"),
    ]

    /// Reads the first amount in a text, such as `¥1,280`, `12,50 €` or `35.000đ`.
    public init?(_ text: String) {
        let digits = text.map { character -> Character in
            // Full-width digits are common on Japanese menus.
            guard let value = character.unicodeScalars.first?.value, (0xFF10...0xFF19).contains(value),
                  let scalar = Unicode.Scalar(value - 0xFF10 + 0x30) else { return character }
            return Character(scalar)
        }
        let normal = String(digits)
        guard let range = normal.range(of: "[0-9]+(?:[.,' ][0-9]{3})*(?:[.,][0-9]{1,2})?(?![0-9])", options: .regularExpression)
        else { return nil }
        guard let amount = Self.amount(String(normal[range])) else { return nil }
        let currency = Self.symbols.first { normal.contains($0.mark) }?.code
            ?? (normal.contains("đ") ? "VND" : nil)
        self.init(amount: amount, currency: currency)
    }

    /// Settles whether a dot or a comma separates thousands or decimals.
    private static func amount(_ text: String) -> Double? {
        let text = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "'", with: "")
        guard let last = text.lastIndex(where: { $0 == "." || $0 == "," }) else { return Double(text) }
        let decimals = text.distance(from: last, to: text.endIndex) - 1
        let plain = text.filter(\.isNumber)
        guard decimals != 3, let value = Double(plain) else { return Double(plain) }
        return value / pow(10, Double(decimals))
    }
}

/// Reference rates published every working day by the European Central Bank.
public struct ExchangeRates: Sendable, Hashable, Codable {
    public static let source = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

    public var date: String
    /// Units of each currency for one euro.
    public var perEuro: [String: Double]

    public init(date: String, perEuro: [String: Double]) {
        self.date = date
        self.perEuro = perEuro.merging(["EUR": 1]) { $1 }
    }

    public init?(xml: String) {
        var date = ""
        var rates: [String: Double] = [:]
        for case .open("cube", let attributes, _) in Markup.tokens(xml) {
            if let time = attributes["time"] { date = time }
            if let code = attributes["currency"], let rate = attributes["rate"].flatMap(Double.init) {
                rates[code] = rate
            }
        }
        guard !rates.isEmpty else { return nil }
        self.init(date: date, perEuro: rates)
    }

    public var currencies: [String] { perEuro.keys.sorted() }

    public func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard let source = perEuro[from], let target = perEuro[to], source > 0 else { return nil }
        return amount / source * target
    }

    public static func download(_ transport: any HTTPTransport = URLSessionTransport()) async throws -> ExchangeRates {
        let response = try await transport.send(HTTPRequest(url: source))
        guard response.isSuccess else { throw TranslationFailure(response: response) }
        guard let rates = ExchangeRates(xml: String(decoding: response.body, as: UTF8.self)) else {
            throw TranslationFailure.badResponse
        }
        return rates
    }
}

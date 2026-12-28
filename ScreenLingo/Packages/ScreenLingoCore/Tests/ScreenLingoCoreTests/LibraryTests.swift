#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import ScreenLingoCore

@Suite struct LibraryTests {
    /// Made by Python's `zipfile`, so the reader is not tested against itself.
    private func fixture(_ name: String) throws -> ZipArchive {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try ZipArchive(url: url)
    }

    @Test func epub() throws {
        let archive = try fixture("book.epub")
        let book = try EPUBReader.book(in: archive, fallbackTitle: "?")
        #expect(book.title == "吾輩は猫である" && book.author == "夏目漱石" && book.language == .japanese)
        #expect(book.cover == "OEBPS/img/cover.png")
        #expect(book.chapters.map(\.title) == ["第一章", "Capitolo & due"])
        #expect(book.chapters[0].parts == [
            .heading("一"), .paragraph("吾輩は猫である。名前はまだ無い。"), .image("OEBPS/img/cover.png"),
            .paragraph("Two lines joined."),
        ])
        // Large enough to need dynamic Huffman tables and long matches.
        #expect(book.chapters[1].parts.count == 400)
        #expect(book.chapters[1].parts[399].text == "Paragraph 399: the quick brown fox, 159201.")
    }

    @Test func comicPagesAreInOrder() throws {
        let archive = try fixture("comic.cbz")
        #expect(ComicReader.pages(in: archive) == ["ch1/2.jpg", "ch1/10.jpg", "ch2/1.png"])
        #expect(try archive.data(for: "ch1/2.jpg") == Data("two".utf8))
    }

    @Test func damagedArchives() throws {
        #expect(throws: ArchiveError.notAnArchive) { try ZipArchive(data: Data("hello".utf8)) }
        let url = try #require(Bundle.module.url(forResource: "book.epub", withExtension: nil, subdirectory: "Fixtures"))
        var data = try Data(contentsOf: url)
        for index in stride(from: 60, to: data.count / 2, by: 7) { data[index] ^= 0x5A }
        #expect(throws: (any Error).self) {
            let archive = try ZipArchive(data: data)
            for entry in archive.entries { _ = try archive.data(for: entry) }
        }
    }

    @Test func plainTextChapters() {
        let book = PlainTextBook.book("序章\nはじめに\n\n第1章 出会い\n本文です。\n第十二話\n続き", title: "本")
        #expect(book.chapters.map(\.title) == ["序章", "第1章 出会い", "第十二話"])
        #expect(PlainTextBook.isHeading("Chapter 12: The end") && PlainTextBook.isHeading("제3화"))
        #expect(!PlainTextBook.isHeading("Partenza immediata"))
    }

    @Test func markupIsForgiving() {
        let parts = HTMLText.parts("<p>a &lt; b &#x1F600; &unknown; <b>c</p><script>if (a<b) {}</script><p title='x>y'>d<ruby>漢<rt>かん</rt></ruby>")
        #expect(parts == [.paragraph("a < b 😀 &unknown; c"), .paragraph("d漢")])
    }

    @Test func legacyEncodings() throws {
        let japanese = "これは日本語の文章です。今日は良い天気ですね。"
        for encoding in [String.Encoding.shiftJIS, .japaneseEUC, .utf8, .utf16] {
            // Foundation on Linux cannot write every one of these.
            guard let data = japanese.data(using: encoding) else { continue }
            #expect(TextDecoding.string(from: data) == japanese, "\(encoding)")
        }
        #expect(TextDecoding.string(from: try #require("perché così".data(using: .windowsCP1252))) == "perché così")
    }
}

@Suite struct MenuTests {
    @Test(arguments: [
        ("¥1,280", 1280, "JPY"), ("12,50 €", 12.5, "EUR"), ("35.000đ", 35000, "VND"), ("８５０円", 850, "JPY"),
        ("HK$ 98.00", 98, "HKD"), ("$4", 4, "USD"), ("1.234,50€", 1234.5, "EUR"),
    ])
    func prices(text: String, amount: Double, currency: String) {
        #expect(PriceTag(text) == PriceTag(amount: amount, currency: currency))
    }

    @Test func rates() throws {
        let xml = """
        <gesmes:Envelope><Cube><Cube time='2026-12-24'><Cube currency='USD' rate='1.2'/><Cube currency='JPY' rate='180'/></Cube></Cube></gesmes:Envelope>
        """
        let rates = try #require(ExchangeRates(xml: xml))
        #expect(rates.date == "2026-12-24" && rates.convert(1800, from: "JPY", to: "EUR") == 10)
        #expect(rates.convert(1, from: "XXX", to: "EUR") == nil)
    }

    @Test func menuIsRead() async throws {
        let json = #"{"l":"ja","c":"JPY","s":[{"n":"Piatti","i":[{"o":"唐揚げ","n":"Karaage","d":"Pollo fritto.","p":680,"a":["soia"]},{"o":"水","n":"Acqua","d":"","p":null,"a":[]}]},{"n":"Vuota","i":[]}]}"#
        let transport = StubTransport([try claudeAnswer(json)])
        let menu = try await MenuReader(model: AnthropicModel(key: "k", transport: transport))
            .read(photos: [Data([1, 2])], text: "唐揚げ 680", target: .italian)
        #expect(menu.sections.count == 1 && menu.dishes.count == 2 && menu.currency == "JPY")
        #expect(try await transport.body()["messages"]?[0]?["content"]?[0]?["type"]?.string == "image")
        var order = Order()
        order.change(menu.dishes[0], by: 2)
        order.change(menu.dishes[1], by: -1)
        #expect(order.total(in: menu) == 1360 && order.quantity(menu.dishes[1]) == 0)
    }
}

@Suite struct StitcherTests {
    /// A page with a fixed header, seen through a window at the given scroll position.
    private func screenshot(_ scroll: Int) -> RowSignature {
        var canvas = Canvas(200, 400)
        for row in 0..<60 {
            let y = row * 24 - scroll + 40
            canvas.fill(CGRect(x: 20, y: y, width: 20 + row * 37 % 150, height: 10), RGB(UInt8(row * 53 % 160), 40, 40))
        }
        canvas.fill(CGRect(x: 0, y: 0, width: 200, height: 40), RGB(30, 90, 200))
        canvas.fill(CGRect(x: 0, y: 370, width: 200, height: 30), RGB(220, 220, 220))
        return canvas.read { RowSignature($0) }
    }

    @Test func overlapIsFound() throws {
        let plan = try #require(ImageStitcher.plan([screenshot(0), screenshot(210), screenshot(350)]))
        #expect(plan == [
            .init(image: 0, rows: 0..<370), .init(image: 1, rows: 160..<370), .init(image: 2, rows: 230..<370),
            .init(image: 2, rows: 370..<400),
        ])
    }

    @Test func strangersAreRefused() {
        var other = Canvas(200, 400, .black)
        for row in 0..<40 { other.fill(CGRect(x: row * 4, y: row * 10, width: 30, height: 5), .white) }
        #expect(ImageStitcher.plan([screenshot(0), other.read { RowSignature($0) }]) == nil)
    }
}

#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import Testing
@testable import ScreenLingoCore

@Suite struct LanguageTests {
    @Test func canonicalTags() {
        #expect(Language("zh_TW").code == "zh-Hant")
        #expect(Language("zh-Hans-CN").code == "zh-Hans")
        #expect(Language("en-US").code == "en")
        #expect(Language("pt").code == "pt-BR")
        #expect(Language("ja-JP") == .japanese)
    }

    @Test func scriptsProveLanguages() {
        #expect(ScriptProfile("設定を開く").provenLanguage == .japanese)
        #expect(ScriptProfile("안녕하세요 Kim").provenLanguage == .korean)
        #expect(ScriptProfile("Impostazioni").provenLanguage == nil)
        #expect(ScriptProfile("12:45 — 98%").hasNoLetters)
    }

    @Test func hanDependsOnHints() {
        let detector = LanguageDetector()
        #expect(detector.language(of: "設定", hints: [.japanese]) == .japanese)
        #expect(detector.language(of: "這個設定沒有開") == .traditionalChinese)
        #expect(detector.language(of: "这个设定没有开") == .simplifiedChinese)
    }
}

@Suite struct LayoutTests {
    @Test func paragraphIsJoined() {
        let blocks = BlockAssembler().blocks(from: [
            line("The quick brown fox jumps over the", 20, 100, 340, 20),
            line("lazy dog near the river bank.", 20, 126, 290, 20),
        ])
        #expect(blocks.map(\.text) == ["The quick brown fox jumps over the lazy dog near the river bank."])
    }

    @Test func menuRowsStayApart() {
        let blocks = BlockAssembler().blocks(from: [
            line("Wi-Fi", 60, 100, 50, 20),
            line("Bluetooth", 60, 148, 90, 20),
            line("Notifications", 60, 196, 120, 20),
        ])
        #expect(blocks.count == 3)
    }

    @Test func pricesStayApart() {
        let blocks = BlockAssembler().blocks(from: [
            line("1,250円", 300, 100, 60, 20), line("1,480円", 300, 114, 60, 20), line("20:30", 300, 128, 50, 20),
        ])
        #expect(blocks.map(\.text) == ["1,250円", "1,480円", "20:30"])
    }

    @Test func titleAndBodyStayApart() {
        let blocks = BlockAssembler().blocks(from: [
            line("Breaking news", 20, 60, 260, 34),
            line("Something happened today in the city", 20, 100, 330, 18),
        ])
        #expect(blocks.map(\.text) == ["Breaking news", "Something happened today in the city"])
    }

    /// Just a little larger than the row below it, and close to it.
    @Test func headingAndRowStayApart() {
        let assembler = BlockAssembler(style: .document)
        let menu = assembler.blocks(from: [line("本日の定食", 20, 100, 105, 26), line("焼き魚定食", 20, 144, 85, 21)])
        #expect(menu.map(\.text) == ["本日の定食", "焼き魚定食"])
        let paragraph = assembler.blocks(from: [line("写真を撮る前に、店の人に声を", 20, 100, 238, 21), line("かけてください。", 20, 130, 128, 20)])
        #expect(paragraph.count == 1)
    }

    @Test func japaneseJoinsWithoutSpaces() {
        #expect(LineJoiner.join(["今日はとても", "いい天気です。"]) == "今日はとてもいい天気です。")
        #expect(LineJoiner.join(["trans-", "lation"]) == "translation")
        #expect(LineJoiner.join(["안녕", "하세요"]) == "안녕 하세요")
    }

    @Test func mangaReadsFromTheRight() {
        let blocks = BlockAssembler(style: .manga).blocks(from: [
            line("左の", 100, 50, 24, 120, vertical: true),
            line("右の", 400, 50, 24, 120, vertical: true),
            line("続き", 372, 50, 24, 100, vertical: true),
        ])
        #expect(blocks.map(\.text) == ["右の続き", "左の"])
        #expect(blocks[0].direction == .vertical)
    }

    @Test func columnsAreReadOneAtATime() {
        let blocks = BlockAssembler(style: .document).blocks(from: [
            line("Left column first line", 20, 100, 200, 18), line("Right column first line", 300, 100, 200, 18),
            line("left second line here", 20, 122, 200, 18), line("right second line here", 300, 122, 200, 18),
        ])
        #expect(blocks.count == 2)
        #expect(blocks[0].text.hasPrefix("Left") && blocks[0].text.hasSuffix("left second line here"))
    }
}

@Suite struct LiveVisionTests {
    @Test func gateWaitsForStillness() {
        func signature(_ y: CGFloat) -> FrameSignature {
            var canvas = Canvas(240, 520)
            canvas.fill(CGRect(x: 20, y: y, width: 180, height: 60), .black)
            return canvas.read { FrameSignature($0) }
        }
        var gate = ChangeGate()
        let frames: [(y: CGFloat, time: Double, isRead: Bool)] = [
            (100, 0, true), (100, 0.1, false), (160, 0.2, false), (220, 0.3, false),
            (220, 0.4, false), (220, 0.5, true), (220, 0.6, false),
        ]
        for frame in frames {
            let isRead = gate.shouldRead(signature(frame.y), at: frame.time)
            #expect(isRead == frame.isRead, "at \(frame.time)")
        }
    }

    @Test func gateDoesNotWaitForeverOnVideo() {
        var gate = ChangeGate()
        var reads = 0
        for frame in 0..<30 {
            var canvas = Canvas(240, 520)
            canvas.fill(CGRect(x: 0, y: CGFloat(frame * 13 % 400), width: 240, height: 90), .black)
            if canvas.read({ gate.shouldRead(FrameSignature($0), at: Double(frame) * 0.1) }) { reads += 1 }
        }
        #expect((4...6).contains(reads))
    }

    @Test func ownWindowIsNotAChange() {
        let before = Canvas(240, 520).read { FrameSignature($0) }
        var canvas = Canvas(240, 520)
        canvas.fill(CGRect(x: 20, y: 400, width: 200, height: 80), .black)
        let after = canvas.read { FrameSignature($0) }
        #expect(after.change(from: before) > 0.05)
        #expect(after.change(from: before, masking: CGRect(x: 0, y: 0.75, width: 1, height: 0.2)) == 0)
    }

    @Test(arguments: [CGFloat(150), 260, 420])
    func windowIsFound(height: CGFloat) throws {
        let aspect: CGFloat = 16 / 9
        let window = CGRect(x: 60, y: 700, width: height * aspect, height: height)
        var canvas = Canvas(900, 1900, RGB(240, 240, 245))
        // Distractors: a yellow button and a yellow bar.
        canvas.fill(CGRect(x: 100, y: 100, width: 300, height: 90), WindowMark.color)
        canvas.fill(CGRect(x: 800, y: 300, width: 8, height: 900), WindowMark.color)
        canvas.fill(window, RGB(20, 20, 22))
        for stroke in WindowMark.strokes(in: window.size) {
            canvas.fill(stroke.offsetBy(dx: window.minX, dy: window.minY), WindowMark.color)
        }
        let found = try #require(canvas.read { WindowLocator(aspectRatio: aspect).locate(in: $0) })
        #expect(abs(found.minX - window.minX) < 12 && abs(found.minY - window.minY) < 12)
        #expect(abs(found.width - window.width) < 24)
    }

    @Test func noWindowNoMatch() {
        var canvas = Canvas(900, 1900)
        canvas.fill(CGRect(x: 100, y: 100, width: 300, height: 90), WindowMark.color)
        #expect(canvas.read { WindowLocator(aspectRatio: 1.7).locate(in: $0) } == nil)
    }

    @Test func cropKeepsPixels() {
        var canvas = Canvas(40, 30)
        canvas.fill(CGRect(x: 10, y: 5, width: 1, height: 1), RGB(9, 8, 7))
        let (size, color, outside) = canvas.read { view in
            let part = view.cropped(to: CGRect(x: 10, y: 5, width: 100, height: 10))
            return (part?.bounds.size, part?[0, 0], view.cropped(to: CGRect(x: 50, y: 0, width: 5, height: 5)) == nil)
        }
        #expect(size == CGSize(width: 30, height: 10) && color == RGB(9, 8, 7) && outside)
    }

    @Test func colorsAreSampled() {
        var canvas = Canvas(300, 100, RGB(18, 18, 20))
        for index in 0..<12 {
            canvas.fill(CGRect(x: 40 + index * 14, y: 40, width: 4, height: 20), RGB(240, 200, 90))
        }
        let colors = canvas.read { ColorSampler($0).colors(of: CGRect(x: 38, y: 38, width: 170, height: 24)) }
        #expect(colors.background == RGB(18, 18, 20))
        #expect(colors.ink == RGB(240, 200, 90))
        #expect(colors.isFlat)
    }

    @Test func translationsSpreadIntoEmptySpace() {
        var canvas = Canvas(600, 400)
        let title = CGRect(x: 40, y: 40, width: 120, height: 24), price = CGRect(x: 460, y: 40, width: 60, height: 24)
        canvas.fill(CGRect(x: 40, y: 80, width: 520, height: 3), .black)
        let found = canvas.read { image in
            SurroundingsReader(image).surroundings(of: [title, price].map { TextBlock(text: "献立表", frame: $0, glyphSize: 24) })
        }
        // To the middle of the gap, and down to the rule but not over it.
        #expect(found[0].spaces[1].minX == 40 && (280...310).contains(found[0].spaces[1].maxX))
        #expect((66...80).contains(found[0].spaces[2].maxY))
        #expect(!found[0].isCentered)
        for a in found[0].spaces { for b in found[1].spaces { #expect(!a.intersects(b)) } }
    }

    @Test func textsUseTheRoomNextToPrices() {
        let canvas = Canvas(1206, 400)
        let dish = TextBlock(text: "焼き魚定食", frame: CGRect(x: 60, y: 40, width: 238, height: 60), glyphSize: 60)
        let price = TextBlock(text: "980円", frame: CGRect(x: 1005, y: 40, width: 138, height: 60), glyphSize: 60)
        let found = canvas.read { SurroundingsReader($0).surroundings(of: [dish, price]) }
        #expect(found[0].spaces[1].maxX > 850 && !found[0].isCentered)
        for a in found[0].spaces { for b in found[1].spaces { #expect(!a.intersects(b)) } }
    }

    @Test func aStrokeAtTheEdgeOfTheFrameDoesNotCloseTheRow() {
        var canvas = Canvas(1206, 200)
        // The frame begins and ends within the ink.
        for x in stride(from: 58, to: 300, by: 12) { canvas.fill(CGRect(x: x, y: 44, width: 6, height: 40), .black) }
        let drink = TextBlock(text: "レモンソーダ", frame: CGRect(x: 60, y: 40, width: 240, height: 48), glyphSize: 48)
        let found = canvas.read { SurroundingsReader($0).surroundings(of: [drink])[0] }
        #expect(!found.isCentered && found.spaces[1].maxX > 900)
    }

    @Test func rowsOfAListGetOneSize() {
        func row(_ text: String, _ width: CGFloat, _ height: CGFloat, y: CGFloat) -> TextBlock {
            TextBlock(text: text, frame: CGRect(x: 60, y: y, width: width, height: height), glyphSize: height)
        }
        let sizes = TypeSizes.sizes(of: [
            row("本日の定食", 290, 70, y: 0), row("焼き魚定食", 236, 56, y: 100), row("海老フライ定食", 331, 60, y: 200),
            row("刺身の盛り合わせ", 378, 66, y: 300), row("ラストオーダーは20時30分です。", 690, 62, y: 400), row("レモンソーダ", 290, 41, y: 500),
            row("OK", 60, 50, y: 600),
        ])
        #expect(Set(sizes[1...6]).count == 1 && abs(sizes[1] - 48) < 2)
        #expect(sizes[0] > 55)
    }

    @Test func buttonsAndBubblesStayInside() {
        var canvas = Canvas(400, 400, RGB(230, 230, 230))
        canvas.fill(CGRect(x: 100, y: 100, width: 200, height: 60), RGB(40, 90, 220))
        let label = TextBlock(text: "送信", frame: CGRect(x: 176, y: 118, width: 48, height: 24), glyphSize: 24)
        let button = canvas.read { SurroundingsReader($0).surroundings(of: [label])[0] }
        #expect(button.isCentered)
        for space in button.spaces { #expect(CGRect(x: 100, y: 100, width: 200, height: 60).contains(space)) }

        // A round bubble: the lower the band, the wider.
        canvas = Canvas(400, 400, .black)
        for y in 60..<340 {
            let half = 100 * (1 - pow(CGFloat(y - 200) / 140, 2)).squareRoot()
            canvas.fill(CGRect(x: (200 - half).rounded(), y: CGFloat(y), width: (half * 2).rounded(), height: 1), .white)
        }
        let columns = TextBlock(
            text: "もう帰る時間だよ", frame: CGRect(x: 145, y: 100, width: 110, height: 200), glyphSize: 44, direction: .vertical
        )
        let bubble = canvas.read { SurroundingsReader($0).surroundings(of: [columns])[0] }
        #expect(bubble.spaces.last!.width > bubble.spaces[1].width + 20)
        #expect(bubble.spaces.allSatisfy { $0.minX > 100 && $0.maxX < 300 })
    }

    @Test func paleBubblesStopTheTextToo() {
        var canvas = Canvas(600, 300, RGB(232, 236, 241))
        let shape = CGRect(x: 20, y: 100, width: 300, height: 80)
        canvas.fill(shape, .white)
        let text = CGRect(x: 44, y: 124, width: 200, height: 32)
        for x in stride(from: 44, to: 244, by: 10) { canvas.fill(CGRect(x: x, y: 126, width: 4, height: 28), .black) }
        let found = canvas.read {
            SurroundingsReader($0).surroundings(of: [TextBlock(text: "明日の集合場所", frame: text, glyphSize: 32)])[0]
        }
        for space in found.spaces { #expect(shape.contains(space)) }
        #expect(found.spaces.last!.minY < text.minY && found.spaces.last!.maxY > text.maxY)
    }

    @Test func coverTakesTheStrokesTheFrameCutOff() {
        var canvas = Canvas(600, 200)
        // The frame starts two pixels into the first stroke; a rule further below is not a stroke.
        canvas.fill(CGRect(x: 38, y: 40, width: 5, height: 40), .black)
        canvas.fill(CGRect(x: 30, y: 96, width: 500, height: 3), .black)
        let title = TextBlock(text: "臨時休館のお知らせ", frame: CGRect(x: 40, y: 40, width: 300, height: 40), glyphSize: 40)
        let cover = canvas.read { SurroundingsReader($0).surroundings(of: [title])[0].spaces[0] }
        #expect(cover.minX < 38 && cover.maxY < 96)
    }

    @Test func pictureIsShownInReadablePages() {
        let screen = CGSize(width: 1200, height: 2600)
        let texts = (0..<8).map { CGRect(x: 100, y: 200 + $0 * 280, width: 900, height: 60) }
        let tall = PicturePages(picture: screen, window: CGSize(width: 900, height: 1200), readableSize: 36)
        let pages = tall.pages(showing: texts, glyphSize: 50)
        #expect(pages.count == 2)
        for text in texts { #expect(pages.contains { $0.integral.contains(text) }) }
        for page in pages { #expect(CGRect(origin: .zero, size: screen).contains(page)) }

        // One bubble is enlarged to the width of the window, and nothing to read shows everything.
        let one = tall.pages(showing: [CGRect(x: 700, y: 900, width: 300, height: 60)], glyphSize: 20)
        #expect(one.count == 1 && one[0].width < 600 && one[0].integral.contains(CGRect(x: 700, y: 900, width: 300, height: 60)))
        #expect(tall.pages(showing: [], glyphSize: 50) == [CGRect(origin: .zero, size: screen)])
    }

    @Test func columnsAreRecognisedByTheirShape() {
        let tall = CGRect(x: 0, y: 0, width: 44, height: 200)
        #expect(RecognizedLine.direction(of: "もう帰る", in: tall, reported: .horizontal) == .vertical)
        #expect(RecognizedLine.direction(of: "I", in: tall, reported: .horizontal) == .horizontal)
        #expect(RecognizedLine.direction(of: "もう帰る", in: CGRect(x: 0, y: 0, width: 180, height: 44), reported: .horizontal) == .horizontal)
    }

    @Test func trackerKeepsIdentityAndText() {
        func block(_ text: String, y: CGFloat, confidence: Double = 0.9) -> TextBlock {
            TextBlock(text: text, frame: CGRect(x: 10, y: y, width: 200, height: 20), glyphSize: 20, confidence: confidence)
        }
        var tracker = BlockTracker()
        let first = tracker.update(with: [block("Settings and privacy", y: 100), block("OK", y: 200)])
        let second = tracker.update(with: [block("Settlngs and privacy", y: 60), block("ON", y: 160)])
        #expect(second[0].id == first[0].id)
        #expect(second[0].block.text == "Settings and privacy")
        #expect(second[0].block.frame.minY == 60)
        #expect(second[1].id != first[1].id)
        let typed = tracker.update(with: [block("Settings and privacy policy", y: 60)])
        #expect(typed[0].id == first[0].id && typed[0].block.text == "Settings and privacy policy")
    }

    @Test func echoIsDropped() {
        var filter = EchoFilter()
        filter.remember(translations: ["Impostazioni e privacy"], originals: ["Settings and privacy"])
        let lines = [line("Impostazioni e", 0, 0, 100, 20), line("Settings", 0, 40, 100, 20)]
        #expect(filter.external(lines, window: nil).map(\.text) == ["Settings"])
        let window = CGRect(x: 0, y: 30, width: 200, height: 60)
        #expect(filter.external(lines, window: window).map(\.text) == ["Impostazioni e"])
    }

    @Test func whatIsBeingTranslatedStaysWhenTheWindowIsHidden() {
        var filter = EchoFilter()
        filter.remember(translations: ["Ci vediamo domani", "WhatsApp"], originals: ["明日会いましょう", "WhatsApp"])
        let screen = [line("明日会いましょう", 0, 0, 300, 40), line("WhatsApp", 0, 60, 200, 40)]
        #expect(filter.external(screen, window: nil).count == 2)
        // The same text a second time, smaller, is the original the window shows.
        let window = [line("明日会いましょう", 500, 0, 150, 20), line("Ci vediamo domani", 500, 30, 200, 24)]
        #expect(filter.external(screen + window, window: nil).map(\.frame) == screen.map(\.frame))
    }
}

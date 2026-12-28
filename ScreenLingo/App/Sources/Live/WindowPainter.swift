import AVFoundation
import CoreGraphics
import ScreenLingoCore
import ScreenLingoKit
import UIKit

/// What the floating window shows.
nonisolated struct WindowContent: Sendable {
    struct Line: Sendable, Equatable, Identifiable {
        var id: Int
        var source: String
        var translation: String?
        /// Still being refined, so it is set in a lighter tone.
        var isDraft = false
        var speaker: String?
    }

    enum Body: Sendable {
        /// Something to say instead of a translation.
        case message(String)
        /// - Parameter followsEnd: keeps the newest lines in view, for captions.
        case lines([Line], followsEnd: Bool)
        case picture(CGImage, blocks: [TranslatedBlock])
    }

    var body: Body
    /// A short note at the bottom, such as why nothing new arrives.
    var note: String?
}

nonisolated struct WindowStyle: Sendable, Equatable {
    var shape: Preferences.WindowShape
    var theme: Preferences.WindowTheme
    var textScale: Double
    var showsOriginal: Bool

    var size: CGSize {
        switch shape {
        case .wide: CGSize(width: 1280, height: 720)
        case .square: CGSize(width: 1080, height: 940)
        case .tall: CGSize(width: 960, height: 1280)
        }
    }

    var background: UIColor {
        switch theme {
        case .ink: UIColor(white: 0.09, alpha: 1)
        case .paper: UIColor(white: 0.97, alpha: 1)
        case .contrast: .black
        }
    }

    var text: UIColor {
        switch theme {
        case .ink: UIColor(white: 0.96, alpha: 1)
        case .paper: UIColor(white: 0.08, alpha: 1)
        case .contrast: .white
        }
    }

    var secondary: UIColor {
        switch theme {
        case .ink: UIColor(white: 0.62, alpha: 1)
        case .paper: UIColor(white: 0.38, alpha: 1)
        case .contrast: UIColor(white: 0.85, alpha: 1)
        }
    }
}

/// Where finished frames go. The renderer is made to be fed from any thread, which its declaration
/// does not say; only the painter uses it.
nonisolated struct FrameOutput: @unchecked Sendable {
    let renderer: AVSampleBufferVideoRenderer
}

/// Draws the floating window, which iOS treats as a video: every change is a new frame.
actor WindowPainter {
    private let output: FrameOutput?
    private var pool: (size: CGSize, pool: CVPixelBufferPool)?
    private var style: WindowStyle
    private var content = WindowContent(body: .message(""))
    private var page = 0
    private var pageCount = 1
    private var onPreview: (@Sendable (CGImage) -> Void)?

    init(output: FrameOutput?, style: WindowStyle) {
        self.output = output
        self.style = style
    }

    func setPreview(_ handler: (@Sendable (CGImage) -> Void)?) {
        onPreview = handler
        paint()
    }

    func setStyle(_ style: WindowStyle) {
        guard style != self.style else { return }
        self.style = style
        paint()
    }

    func show(_ content: WindowContent) {
        self.content = content
        paint()
    }

    func turnPage(by offset: Int) {
        guard pageCount > 1 else { return }
        page = (page + offset + pageCount) % pageCount
        paint()
    }

    /// Paints again even if nothing changed: a layer that was flushed shows nothing until then.
    func repaint() { paint() }

    // MARK: Painting

    /// Draws a window without showing it, for the example in the app.
    static func image(of content: WindowContent, style: WindowStyle) async -> CGImage? {
        let painter = WindowPainter(output: nil, style: style)
        return await painter.image(of: content)
    }

    private func image(of content: WindowContent) -> CGImage? {
        self.content = content
        let bounds = CGRect(origin: .zero, size: style.size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: style.size, format: format).image { draw(in: bounds, $0.cgContext) }.cgImage
    }

    private func paint() {
        let size = style.size
        if pool?.size != size {
            pool = makePixelBufferPool(width: Int(size.width), height: Int(size.height)).map { (size, $0) }
        }
        guard let pool else { return }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool.pool, &buffer)
        guard let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return }
        let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )
        var preview: CGImage?
        if let context {
            // UIKit draws text from the top left.
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            draw(in: CGRect(origin: .zero, size: size), context)
            UIGraphicsPopContext()
            if onPreview != nil { preview = context.makeImage() }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        CVBufferSetAttachment(
            buffer, kCVImageBufferCGColorSpaceKey, CGColorSpace(name: CGColorSpace.sRGB)!, .shouldPropagate
        )
        enqueue(buffer)
        if let preview { onPreview?(preview) }
    }

    private func enqueue(_ buffer: CVPixelBuffer) {
        guard let renderer = output?.renderer, let format = try? CMVideoFormatDescription(imageBuffer: buffer) else { return }
        let timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid
        )
        guard let sample = try? CMSampleBuffer(
            imageBuffer: buffer, formatDescription: format, sampleTiming: timing
        ) else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
            attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
        }
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
    }

    private func draw(in bounds: CGRect, _ context: CGContext) {
        style.background.setFill()
        context.fill(bounds)

        let markRoom = bounds.height * 0.1
        let margin = bounds.height * 0.055
        var area = CGRect(
            x: markRoom, y: margin, width: bounds.width - markRoom - margin, height: bounds.height - margin * 2
        )
        if let note = content.note { area.size.height -= drawNote(note, in: area) }

        switch content.body {
        case .message(let text):
            pageCount = 1
            let fitter = TextFitter(weight: .regular)
            drawLine(text, at: area.minY, in: area, fitter: fitter, size: 46, color: style.secondary, centered: true)
        case .lines(let lines, let followsEnd):
            drawLines(lines, followsEnd: followsEnd, in: area)
        case .picture(let image, let blocks):
            drawPicture(image, blocks, in: area, context)
        }

        UIColor(WindowMark.color).setFill()
        for stroke in WindowMark.strokes(in: bounds.size) { context.fill(stroke) }
    }

    private func drawNote(_ note: String, in area: CGRect) -> CGFloat {
        let fitter = TextFitter(weight: .regular)
        let size: CGFloat = 28
        let height = min(fitter.height(of: note, width: area.width, size: size), size * 2.6)
        (note as NSString).draw(
            with: CGRect(x: area.minX, y: area.maxY - height, width: area.width, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: fitter.attributes(size: size, color: style.secondary), context: nil
        )
        return height + 14
    }

    private func drawLine(
        _ text: String, at y: CGFloat, in area: CGRect, fitter: TextFitter, size: CGFloat, color: UIColor,
        centered: Bool = false
    ) {
        let height = fitter.height(of: text, width: area.width, size: size)
        let top = centered ? area.midY - height / 2 : y
        (text as NSString).draw(
            with: CGRect(x: area.minX, y: top, width: area.width, height: height),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: fitter.attributes(size: size, color: color), context: nil
        )
    }

    // MARK: Lines

    private struct Placed { var line: WindowContent.Line; var sourceHeight: CGFloat; var height: CGFloat }

    private func drawLines(_ lines: [WindowContent.Line], followsEnd: Bool, in area: CGRect) {
        guard !lines.isEmpty else { return }
        let smallest = 40 * style.textScale, largest = 76 * style.textScale
        // Few words fill the window; many shrink to the reading size, then go on to further pages.
        var size = smallest
        for candidate in stride(from: largest, to: smallest, by: -4 * style.textScale)
        where pages(lines, size: candidate, in: area).count == 1 {
            size = candidate
            break
        }
        let pages = pages(lines, size: size, in: area)
        pageCount = pages.count
        page = followsEnd ? pages.count - 1 : min(page, pages.count - 1)

        var y = area.minY
        let height = pages[page].map(\.height).reduce(0, +)
        if followsEnd { y = max(y, area.maxY - height) } else if pages.count == 1 { y += max(0, area.height - height) / 2 }
        for placed in pages[page] {
            let line = placed.line
            var top = y
            if placed.sourceHeight > 0 {
                drawLine(
                    source(of: line), at: top, in: area, fitter: sourceFitter, size: size * 0.6, color: style.secondary
                )
                top += placed.sourceHeight
            }
            drawLine(
                line.translation ?? line.source, at: top, in: area, fitter: textFitter, size: size,
                color: line.translation == nil || line.isDraft ? style.text.withAlphaComponent(0.72) : style.text
            )
            y += placed.height
        }
        if pages.count > 1, !followsEnd { drawPageNumber(of: pages.count, in: area) }
    }

    private var textFitter: TextFitter { TextFitter(weight: style.theme == .contrast ? .bold : .semibold) }
    private var sourceFitter: TextFitter { TextFitter(weight: .regular) }

    private func source(of line: WindowContent.Line) -> String {
        [line.speaker, line.source].compactMap(\.self).joined(separator: "  ")
    }

    private func pages(_ lines: [WindowContent.Line], size: CGFloat, in area: CGRect) -> [[Placed]] {
        var pages: [[Placed]] = [[]]
        var used: CGFloat = 0
        for line in lines {
            let showsSource = style.showsOriginal && line.translation != nil && line.translation != line.source
            let sourceHeight = showsSource
                ? sourceFitter.height(of: source(of: line), width: area.width, size: size * 0.6) : 0
            let height = sourceHeight + size * 0.42
                + textFitter.height(of: line.translation ?? line.source, width: area.width, size: size)
            if used + height > area.height, !(pages.last?.isEmpty ?? true) {
                pages.append([])
                used = 0
            }
            pages[pages.count - 1].append(Placed(line: line, sourceHeight: sourceHeight, height: height))
            used += height
        }
        return pages
    }

    private func drawPageNumber(of count: Int, in area: CGRect) {
        let text = "\(page + 1)/\(count)" as NSString
        let attributes = TextFitter(weight: .medium).attributes(size: 26, color: style.secondary)
        let size = text.size(withAttributes: attributes)
        let place = CGPoint(x: area.maxX - size.width, y: area.maxY - size.height + 18)
        // Over a picture the number needs a ground to be read on.
        style.background.setFill()
        UIBezierPath(
            roundedRect: CGRect(origin: place, size: size).insetBy(dx: -12, dy: -4), cornerRadius: 12
        ).fill()
        text.draw(at: place, withAttributes: attributes)
    }

    // MARK: Picture

    private func drawPicture(_ image: CGImage, _ blocks: [TranslatedBlock], in area: CGRect, _ context: CGContext) {
        let size = CGSize(width: image.width, height: image.height)
        let translated = blocks.filter { $0.translation != nil }
        let glyphs = translated.map(\.glyphSize).sorted()
        let pages = PicturePages(picture: size, window: area.size, readableSize: 36 * style.textScale)
            .pages(showing: translated.map(\.frame), glyphSize: glyphs.isEmpty ? 0 : glyphs[glyphs.count / 2])
        pageCount = pages.count
        page = min(page, pages.count - 1)

        let part = pages[page]
        let scale = min(area.width / part.width, area.height / part.height)
        let target = CGRect(
            x: area.midX - part.width * scale / 2, y: area.midY - part.height * scale / 2,
            width: part.width * scale, height: part.height * scale
        )
        context.saveGState()
        context.clip(to: target)
        context.interpolationQuality = .high
        context.translateBy(x: target.minX, y: target.minY)
        UIImage(cgImage: image).draw(in: CGRect(
            x: -part.minX * scale, y: -part.minY * scale, width: size.width * scale, height: size.height * scale
        ))
        BlockArtist().draw(blocks, scale: scale, origin: part.origin)
        context.restoreGState()
        if pages.count > 1 { drawPageNumber(of: pages.count, in: area) }
    }
}

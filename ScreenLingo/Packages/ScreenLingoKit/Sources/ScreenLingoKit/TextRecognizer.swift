import CoreGraphics
import CoreVideo
import Foundation
import ScreenLingoCore
import ImageIO
import Vision

/// Reads text in images with Vision, on the device.
public struct TextRecognizer: Sendable {
    public var languages: [Language]
    /// Fast reading loses small and stylised text; it is meant for old devices.
    public var isAccurate = true
    public var words: [String] = []

    /// - Parameter languages: likely languages, the likeliest first. Empty to recognise them.
    public init(languages: [Language] = []) {
        self.languages = languages
    }

    public func lines(in image: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> [RecognizedLine] {
        let size = orientation.isSideways
            ? CGSize(width: image.height, height: image.width) : CGSize(width: image.width, height: image.height)
        return Self.lines(try await request().perform(on: image, orientation: orientation), in: size, region: nil)
    }

    /// - Parameter region: the part to read, in pixels from the top left. Frames in the result
    ///   are in the coordinates of the whole image.
    public func lines(in buffer: CVPixelBuffer, region: CGRect? = nil) async throws -> [RecognizedLine] {
        let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        var request = request()
        let normalized = region.map { NormalizedRect(imageRect: $0, in: size).verticallyFlipped() }
        if let normalized { request.regionOfInterest = normalized }
        return Self.lines(try await request.perform(on: buffer), in: size, region: normalized)
    }

    private func request() -> RecognizeTextRequest {
        var request = RecognizeTextRequest()
        request.recognitionLevel = isAccurate ? .accurate : .fast
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = languages.isEmpty
        if !languages.isEmpty {
            let supported = request.supportedRecognitionLanguages
            let wanted = (languages + [.english]).map(\.locale)
            // Vision names languages with regions ("ja-JP"); match on what identifies them.
            request.recognitionLanguages = wanted.compactMap { language in
                supported.first { Language($0) == Language(language) }
            }
        }
        request.customWords = words
        return request
    }

    private static func lines(
        _ observations: [RecognizedTextObservation], in size: CGSize, region: NormalizedRect?
    ) -> [RecognizedLine] {
        observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence > 0.25 else { return nil }
            let box = observation.boundingBox
            let frame = region.map { box.toImageCoordinates(from: $0, imageSize: size, origin: .upperLeft) }
                ?? box.toImageCoordinates(size, origin: .upperLeft)
            return RecognizedLine(
                text: candidate.string, frame: frame, confidence: Double(candidate.confidence),
                direction: RecognizedLine.direction(
                    of: candidate.string, in: frame,
                    reported: observation.textDirection == .topToBottom ? .vertical : .horizontal
                ),
                continues: observation.shouldWrapToNextLine
            )
        }
    }
}

extension CGImagePropertyOrientation {
    var isSideways: Bool { [.left, .right, .leftMirrored, .rightMirrored].contains(self) }
}

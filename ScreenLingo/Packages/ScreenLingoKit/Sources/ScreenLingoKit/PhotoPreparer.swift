import CoreImage
import CoreImage.CIFilterBuiltins
import ScreenLingoCore
import ImageIO
import UIKit
import Vision

/// Gets pictures ready for reading: the right way up, a sensible size, photographed pages
/// straightened, and overlapping screenshots joined into one.
public struct PhotoPreparer: Sendable {
    /// More pixels than this make reading slower without making it better.
    public var longestSide = 3200

    public init() {}

    public func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        // Long screenshots are narrow: limiting their height would make them unreadable.
        let isLong = max(width, height) > min(width, height) * 3
        let limit = isLong ? max(width, height) : longestSide
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// Cuts out a photographed page and flattens its perspective. Returns `nil` when there is no
    /// page to be sure about, or when it already fills the picture.
    public func straightened(_ image: CGImage) async -> CGImage? {
        guard let page = try? await DetectDocumentSegmentationRequest().perform(on: image), page.confidence > 0.85 else {
            return nil
        }
        let size = CGSize(width: image.width, height: image.height)
        let corners = [page.topLeft, page.topRight, page.bottomRight, page.bottomLeft].map {
            $0.toImageCoordinates(size, origin: .lowerLeft)
        }
        let share = Self.area(corners) / (size.width * size.height)
        guard share > 0.2, share < 0.95 else { return nil }

        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = CIImage(cgImage: image)
        filter.topLeft = corners[0]
        filter.topRight = corners[1]
        filter.bottomRight = corners[2]
        filter.bottomLeft = corners[3]
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }

    private static func area(_ points: [CGPoint]) -> CGFloat {
        abs(points.indices.reduce(0) { sum, index in
            let a = points[index], b = points[(index + 1) % points.count]
            return sum + a.x * b.y - b.x * a.y
        }) / 2
    }

    /// Joins screenshots taken while scrolling. `nil` when they do not overlap.
    public func joined(_ images: [CGImage]) -> CGImage? {
        guard images.count > 1, Set(images.map(\.width)).count == 1 else { return nil }
        let signatures = images.compactMap { $0.withPixels { RowSignature($0) } }
        guard signatures.count == images.count, let slices = ImageStitcher.plan(signatures) else { return nil }
        let size = CGSize(width: images[0].width, height: slices.map(\.rows.count).reduce(0, +))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            var y: CGFloat = 0
            for slice in slices {
                let image = images[slice.image]
                let part = CGRect(x: 0, y: slice.rows.lowerBound, width: image.width, height: slice.rows.count)
                guard let piece = image.cropping(to: part) else { continue }
                UIImage(cgImage: piece).draw(at: CGPoint(x: 0, y: y))
                y += part.height
            }
        }.cgImage
    }

    public static func jpeg(_ image: CGImage, longestSide: Int = 1568, quality: CGFloat = 0.8) -> Data? {
        let scale = min(1, CGFloat(longestSide) / CGFloat(max(image.width, image.height)))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: quality) { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

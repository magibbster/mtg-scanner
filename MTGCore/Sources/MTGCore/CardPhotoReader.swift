#if canImport(Vision)
import CoreImage
import Vision

/// Reads the name and the tiny print of a card in a camera image.
public enum CardPhotoReader {
    /// Where a rectangle of the camera view ends up in the photo, as fractions from the top left.
    /// The view shows the photo centred and enlarged to fill it.
    public static func region(of frame: CGRect, inViewOf view: CGSize, photoSize photo: CGSize) -> CGRect {
        let scale = max(view.width / photo.width, view.height / photo.height)
        let shown = CGSize(width: photo.width * scale, height: photo.height * scale)
        return CGRect(x: (frame.minX + (shown.width - view.width) / 2) / shown.width,
                      y: (frame.minY + (shown.height - view.height) / 2) / shown.height,
                      width: frame.width / shown.width, height: frame.height / shown.height)
    }

    /// What one camera image shows.
    public struct Look: Sendable {
        public var name: String?
        /// Everything near the top. On unusual cards the name can be lower down, or not the biggest text.
        public var titles: [String]
        public var smallPrint: String
    }

    private static let context = CIContext()

    /// `cardRegion` is roughly where the card is, as fractions of the upright image from the top left.
    public static func read(_ image: CIImage, cardRegion: CGRect) -> Look {
        // Core Image and Vision measure from the bottom left.
        let expected = CGRect(x: cardRegion.minX, y: 1 - cardRegion.maxY, width: cardRegion.width, height: cardRegion.height)
        var card = outline(in: image, near: expected) ?? expected
        // The outline can be the inside of the border, and the print sits right at the edge.
        card = card.insetBy(dx: -card.width * 0.06, dy: -card.height * 0.06)

        let title = text(in: image, card: card, from: 0, to: 0.27, pixels: 1200)
        let print = text(in: image, card: card, from: 0.78, to: 1, pixels: 2400)
        // The name can be a little low if the card isn't quite in the frame, and lower still on unusual cards.
        let name = CardTextParser.name(in: title) ?? CardTextParser.name(in: title, above: 0.27)
        return Look(name: name, titles: title.map(\.text), smallPrint: print.map(\.text).joined(separator: "\n"))
    }

    /// Reads a horizontal strip of the card, given as fractions from its top, at about `width` pixels wide.
    private static func text(in image: CIImage, card: CGRect, from top: Double, to bottom: Double, pixels width: Double) -> [TextLine] {
        let extent = image.extent
        let strip = CGRect(x: extent.minX + card.minX * extent.width,
                           y: extent.minY + (card.maxY - bottom * card.height) * extent.height,
                           width: card.width * extent.width,
                           height: (bottom - top) * card.height * extent.height).intersection(extent)
        guard strip.width > 1, strip.height > 1 else { return [] }
        let enlarged = image.cropped(to: strip)
            .applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": width / strip.width])
        guard let pixels = context.createCGImage(enlarged, from: enlarged.extent) else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false // it would "fix" set codes and numbers
        try? VNImageRequestHandler(cgImage: pixels).perform([request])
        return (request.results ?? [])
            .sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { result in
                result.topCandidates(1).first.map {
                    TextLine($0.string, x: result.boundingBox.midX, y: top + (1 - result.boundingBox.midY) * (bottom - top))
                }
            }
    }

    /// How far to zoom so that a card filling the frame is far enough away for the camera to focus.
    /// `fieldOfView` is across the width of the upright image, in degrees; distances are in millimetres.
    public static func zoom(minimumFocusDistance: Double, fieldOfView: Double, cardShareOfWidth: Double) -> Double {
        guard minimumFocusDistance > 0, fieldOfView > 0, cardShareOfWidth > 0 else { return 1 }
        let distance = 63 / cardShareOfWidth / 2 / tan(fieldOfView / 2 * .pi / 180)
        return min(max(1, minimumFocusDistance * 1.1 / distance), 3)
    }

    private static func outline(in photo: CIImage, near expected: CGRect) -> CGRect? {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.6
        request.maximumAspectRatio = 0.85
        request.minimumSize = 0.3
        request.maximumObservations = 8
        // A small copy is enough to find the edges, and much quicker.
        let shrink = min(1, 800 / max(photo.extent.width, 1))
        try? VNImageRequestHandler(ciImage: photo.transformed(by: CGAffineTransform(scaleX: shrink, y: shrink))).perform([request])
        return (request.results ?? []).map(\.boundingBox)
            .filter { box in
                let overlap = box.intersection(expected)
                let union = box.width * box.height + expected.width * expected.height - overlap.width * overlap.height
                return overlap.width * overlap.height / union > 0.6
            }
            .max { $0.width * $0.height < $1.width * $1.height }
    }
}
#endif

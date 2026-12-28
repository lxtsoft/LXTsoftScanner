import Foundation
import UIKit
import Vision

enum AutoCropService {
    static func detectQuad(in image: UIImage) -> CropQuad? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 5
        request.minimumConfidence = 0.55
        request.minimumSize = 0.15
        request.quadratureTolerance = 30
        request.minimumAspectRatio = 0.15

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
        do {
            try handler.perform([request])
            guard let observation = request.results?.max(by: { $0.confidence < $1.confidence }) else {
                return nil
            }
            // Vision uses bottom-left origin; the editor model uses top-left origin.
            return CropQuad(
                topLeft: CGPoint(x: observation.topLeft.x, y: 1 - observation.topLeft.y),
                topRight: CGPoint(x: observation.topRight.x, y: 1 - observation.topRight.y),
                bottomLeft: CGPoint(x: observation.bottomLeft.x, y: 1 - observation.bottomLeft.y),
                bottomRight: CGPoint(x: observation.bottomRight.x, y: 1 - observation.bottomRight.y)
            ).clamped()
        } catch {
            return nil
        }
    }

    static func correctedImage(_ image: UIImage, quad: CropQuad) -> UIImage {
        let page = ScanPage(imageFileName: "auto-crop", filter: .original, cropQuad: quad)
        return ImageProcessingService.render(page: page, original: image, maxDimension: 4032)
    }

    static func splitBookSpread(_ image: UIImage, seamRatio: CGFloat = 0.5) -> [UIImage] {
        guard let cgImage = image.cgImage else { return [image] }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let seam = min(max(seamRatio, 0.35), 0.65) * width
        let overlap = min(width * 0.015, 28)

        let leftRect = CGRect(x: 0, y: 0, width: max(1, seam - overlap), height: height)
        let rightRect = CGRect(x: min(width - 1, seam - overlap), y: 0, width: max(1, width - seam + overlap), height: height)
        let left = cgImage.cropping(to: leftRect).map { UIImage(cgImage: $0, scale: 1, orientation: .up) } ?? image
        let right = cgImage.cropping(to: rightRect).map { UIImage(cgImage: $0, scale: 1, orientation: .up) } ?? image
        return [left, right]
    }
}

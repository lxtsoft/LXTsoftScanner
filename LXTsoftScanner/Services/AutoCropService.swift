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

    static func recommendedRotation(for image: UIImage, allowsHalfTurn: Bool = true) -> Int {
        let maxAnalysisDimension: CGFloat = 1600
        let longest = max(image.size.width, image.size.height)
        let analysisScale = longest > maxAnalysisDimension ? maxAnalysisDimension / longest : 1
        let analysisSize = CGSize(
            width: max(1, image.size.width * analysisScale),
            height: max(1, image.size.height * analysisScale)
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let analysisImage = UIGraphicsImageRenderer(size: analysisSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: analysisSize))
        }
        guard let cgImage = analysisImage.cgImage else { return 0 }
        let candidates: [(turns: Int, orientation: CGImagePropertyOrientation)] = [
            (0, .up),
            (1, .right),
            (2, .down),
            (3, .left)
        ]

        let scores = candidates.map { candidate -> OrientationScore in
            let request = VNRecognizeTextRequest()
            // Orientation detection runs on every newly captured page, so use
            // the fast recognizer plus line-shape evidence instead of four slow
            // accurate OCR passes.
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.minimumTextHeight = 0.004

            let handler = VNImageRequestHandler(
                cgImage: cgImage,
                orientation: candidate.orientation,
                options: [:]
            )
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                let confidence = observations.reduce(0.0) { $0 + Double($1.confidence) }
                let characters = observations
                    .compactMap { $0.topCandidates(1).first?.string }
                    .joined()
                let meaningfulCharacters = characters.unicodeScalars.reduce(0) { count, scalar in
                    CharacterSet.alphanumerics.contains(scalar) ? count + 1 : count
                }
                let horizontalShapeScore = observations.reduce(0.0) { total, observation in
                    let box = observation.boundingBox
                    let ratio = Double(box.width / max(box.height, 0.001))
                    return total + Double(observation.confidence) * min(max(ratio, 0.0), 3.0)
                }
                let score = confidence
                    + Double(min(observations.count, 40)) * 0.20
                    + Double(min(meaningfulCharacters, 600)) * 0.008
                    + horizontalShapeScore * 0.45
                return OrientationScore(turns: candidate.turns, observations: observations.count, score: score)
            } catch {
                return OrientationScore(turns: candidate.turns, observations: 0, score: 0)
            }
        }

        let baseline = scores.first { $0.turns == 0 }?.score ?? 0
        #if DEBUG
        print("ROTATION_SCORES " + scores.map {
            "turns=\($0.turns) observations=\($0.observations) score=\($0.score)"
        }.joined(separator: " | "))
        #endif
        let eligibleScores = allowsHalfTurn ? scores : scores.filter { $0.turns % 2 == 1 }
        guard let best = eligibleScores.max(by: { $0.score < $1.score }),
              best.turns != 0,
              best.observations >= 1,
              best.score > baseline + 1.10,
              best.score > max(1.50, baseline * 1.18) else {
            return 0
        }
        return best.turns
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

private struct OrientationScore {
    let turns: Int
    let observations: Int
    let score: Double
}

import Foundation
import UIKit
import Vision

enum AutoCropPurpose {
    case importedPhoto
    case documentCamera
}

enum AutoCropService {
    private static let documentCameraMinimumInset: CGFloat = 0.0080
    private static let borderDetectionSafetyInset: CGFloat = 0.0025

    struct PageOrientation {
        var rotationQuarterTurns: Int = 0
        var flipVertical: Bool = false
        var score: Double = 0
    }

    private struct BorderTrim {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0

        var maximum: CGFloat { max(max(top, left), max(bottom, right)) }
    }

    static func detectQuad(in image: UIImage) -> CropQuad? {
        guard let cgImage = image.cgImage else { return nil }
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 16
        request.minimumConfidence = 0.35
        request.minimumSize = 0.12
        request.quadratureTolerance = 35
        request.minimumAspectRatio = 0.12

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
        do {
            try handler.perform([request])
            let candidates = (request.results ?? []).compactMap { observation -> (CropQuad, Double)? in
                // Vision uses bottom-left origin; the editor model uses top-left origin.
                let quad = CropQuad(
                    topLeft: CGPoint(x: observation.topLeft.x, y: 1 - observation.topLeft.y),
                    topRight: CGPoint(x: observation.topRight.x, y: 1 - observation.topRight.y),
                    bottomLeft: CGPoint(x: observation.bottomLeft.x, y: 1 - observation.bottomLeft.y),
                    bottomRight: CGPoint(x: observation.bottomRight.x, y: 1 - observation.bottomRight.y)
                ).clamped()
                let area = normalizedArea(of: quad)
                guard area >= 0.08 else { return nil }
                let center = quadCenter(quad)
                let centerOffset = hypot(center.x - 0.5, center.y - 0.5)
                // The old implementation selected the highest-confidence rectangle
                // even when it was a small table or text box. Favor the outer page:
                // confidence still matters, but a candidate covering more of the
                // frame is substantially more likely to be the document boundary.
                let areaScore = min(area / 0.72, 1.0)
                let score = Double(observation.confidence) * 0.62
                    + areaScore * 0.38
                    - Double(centerOffset) * 0.12
                return (quad, score)
            }
            return candidates.max(by: { $0.1 < $1.1 })?.0
        } catch {
            return nil
        }
    }

    static func autoCropQuad(in image: UIImage, purpose: AutoCropPurpose) -> CropQuad? {
        let workingQuad: CropQuad

        if purpose == .documentCamera {
            // VNDocumentCamera has already rectified the page. A second Vision
            // rectangle can lock onto an inner text box and create black corner
            // triangles, so measure and trim the actual capture edges instead.
            workingQuad = .full
        } else {
            guard let detected = detectQuad(in: image),
                  normalizedArea(of: detected) >= 0.10 else { return nil }
            workingQuad = detected
        }

        let previewPage = ScanPage(
            imageFileName: "border-analysis",
            filter: .original,
            cropQuad: workingQuad
        )
        let preview = ImageProcessingService.render(
            page: previewPage,
            original: image,
            maxDimension: 900,
            includeAnnotations: false
        )
        var trim = borderTrimFractions(in: preview)
        if purpose == .documentCamera {
            // Perspective correction samples up to the detected boundary. Even a
            // clean-looking VNDocumentCamera result can retain chromatic fringes
            // after Smart HD sharpening, so always step inside by a small margin.
            trim.top = max(trim.top, documentCameraMinimumInset)
            trim.left = max(trim.left, documentCameraMinimumInset)
            trim.bottom = max(trim.bottom, documentCameraMinimumInset)
            trim.right = max(trim.right, documentCameraMinimumInset)
        }

        var refined = inset(workingQuad, trim: trim).clamped()
        if purpose == .documentCamera {
            // Perspective correction can still leave a one-pixel opaque seam
            // after sampling near the source edge. Measure the corrected result
            // itself and trim that residual seam without another Vision guess.
            let edgePage = ScanPage(
                imageFileName: "edge-analysis",
                filter: .original,
                cropQuad: refined
            )
            let edgePreview = ImageProcessingService.render(
                page: edgePage,
                original: image,
                maxDimension: 900,
                includeAnnotations: false
            )
            // Only a sub-percent dark sampling seam can remain here. A wide
            // second trim cuts into handwriting and table rows near the paper
            // edge, so cap this pass strictly at 0.4%.
            let residualTrim = borderTrimFractions(
                in: edgePreview,
                safetyInset: 0,
                limit: 0.0040
            )
            refined = inset(refined, trim: residualTrim).clamped()
        }
        guard normalizedArea(of: refined) >= 0.07 else { return nil }
        return refined
    }

    static func recommendedRotation(for image: UIImage, allowsHalfTurn: Bool = true) -> Int {
        guard let cgImage = analysisCGImage(for: image) else { return 0 }
        let candidates: [(turns: Int, orientation: CGImagePropertyOrientation)] = [
            (0, .up),
            (1, .right),
            (2, .down),
            (3, .left)
        ]

        let scores = candidates.map { candidate -> OrientationScore in
            let result = textOrientationScore(cgImage, orientation: candidate.orientation)
            return OrientationScore(
                turns: candidate.turns,
                observations: result.observations,
                score: result.score
            )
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

    /// Detects all eight page orientations (four rotations × vertical mirror)
    /// because VNDocumentCamera can return vertically mirrored pages in some
    /// capture postures. The returned geometry is the exact transform that must
    /// be applied by ImageProcessingService before enhancement.
    static func recommendedPageOrientation(for image: UIImage) -> PageOrientation {
        guard let base = analysisCIImage(for: image),
              let cgImage = orientationContext.createCGImage(base, from: base.extent) else {
            return PageOrientation()
        }

        var candidateImages: [(turns: Int, flipVertical: Bool, cg: CGImage)] = []
        for flip in [false, true] {
            let transformed = flip ? verticallyFlipped(base) : base
            for turns in 0..<4 {
                let rotated = rotated(transformed, quarterTurns: turns)
                guard let candidateCG = orientationContext.createCGImage(
                    rotated,
                    from: rotated.extent
                ) else { continue }
                candidateImages.append((turns, flip, candidateCG))
            }
        }

        func evaluate(_ accurate: Bool) -> [(turns: Int, flipVertical: Bool, score: Double, observations: Int)] {
            candidateImages.map { candidate in
                let result = textOrientationScore(candidate.cg, orientation: .up, accurate: accurate)
                return (candidate.turns, candidate.flipVertical, result.score, result.observations)
            }
        }

        var candidates = evaluate(false)
        #if DEBUG
        print("ORIENTATION_SCORES " + candidates.map {
            "turns=\($0.turns) flipV=\($0.flipVertical) obs=\($0.observations) score=\($0.score)"
        }.joined(separator: " | "))
        #endif

        func choose(_ scores: [(turns: Int, flipVertical: Bool, score: Double, observations: Int)]) -> PageOrientation {
            let baseline = scores.first { $0.turns == 0 && !$0.flipVertical }?.score ?? 0
            // All eight D4 orientations are eligible, including pure 180-degree
            // rotation: VNDocumentCamera returns 180-degree pages in real
            // captures, and excluding that candidate made them uncorrectable.
            guard let best = scores.max(by: { $0.score < $1.score }),
                  best.observations >= 1,
                  !(best.turns == 0 && !best.flipVertical),
                  best.score > baseline + 1.10,
                  best.score > max(1.50, baseline * 1.18) else {
                return PageOrientation()
            }
            return PageOrientation(
                rotationQuarterTurns: best.turns,
                flipVertical: best.flipVertical,
                score: best.score
            )
        }

        var decision = choose(candidates)
        // Handwriting yields weak fast-recognition scores; re-evaluate all
        // eight candidates with the accurate recognizer before accepting a
        // no-change decision, a marginal winner, or a 180-degree decision.
        let baseline = candidates.first { $0.turns == 0 && !$0.flipVertical }?.score ?? 0
        let bestScore = candidates.map(\.score).max() ?? 0
        let needsHalfTurnReview = decision.rotationQuarterTurns == 2 && !decision.flipVertical
        if decision.score < 30 || bestScore < baseline * 1.50 || needsHalfTurnReview {
            candidates = evaluate(true)
            #if DEBUG
            print("ORIENTATION_ACCURATE " + candidates.map {
                "turns=\($0.turns) flipV=\($0.flipVertical) obs=\($0.observations) score=\($0.score)"
            }.joined(separator: " | "))
            #endif
            decision = choose(candidates)
        }
        return decision
    }

    private static let orientationContext: CIContext = {
        let options: [CIContextOption: Any] = [
            .useSoftwareRenderer: false,
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any
        ]
        return CIContext(options: options)
    }()

    private static func analysisCGImage(for image: UIImage) -> CGImage? {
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
        return analysisImage.cgImage
    }

    private static func analysisCIImage(for image: UIImage) -> CIImage? {
        let base = ImageProcessingService.normalized(image)
        guard let ci = CIImage(image: base) else { return nil }
        let longest = max(ci.extent.width, ci.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1.0, 1600 / longest)
        return ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    }

    private static func originNormalized(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.origin.x != 0 || extent.origin.y != 0 else { return image }
        return image.transformed(
            by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY)
        )
    }

    private static func verticallyFlipped(_ image: CIImage) -> CIImage {
        let extent = originNormalized(image).extent
        let center = extent.center
        var transform = CGAffineTransform(translationX: center.x, y: center.y)
        transform = transform.scaledBy(x: 1, y: -1)
        transform = transform.translatedBy(x: -center.x, y: -center.y)
        return originNormalized(image.transformed(by: transform))
    }

    private static func rotated(_ image: CIImage, quarterTurns: Int) -> CIImage {
        var output = originNormalized(image)
        for _ in 0..<((quarterTurns % 4) + 4) % 4 {
            let extent = output.extent
            let center = extent.center
            var transform = CGAffineTransform(translationX: center.x, y: center.y)
            transform = transform.rotated(by: -CGFloat.pi / 2)
            transform = transform.translatedBy(x: -center.x, y: -center.y)
            output = originNormalized(output.transformed(by: transform))
        }
        return output
    }

    private static func textOrientationScore(
        _ cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        accurate: Bool = false
    ) -> (score: Double, observations: Int) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = accurate ? .accurate : .fast
        request.usesLanguageCorrection = accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.minimumTextHeight = 0.004

        let handler = VNImageRequestHandler(
            cgImage: cgImage,
            orientation: orientation,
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
            // Recognized alphanumeric/CJK characters are the strongest signal
            // distinguishing upright text from rotated or mirrored text. Line
            // aspect ratio is orientation-agnostic for 180-degree pages, so it
            // receives a lower weight than character readability.
            let score = confidence
                + Double(min(observations.count, 40)) * 0.20
                + Double(min(meaningfulCharacters, 600)) * 0.020
                + horizontalShapeScore * 0.25
            return (score, observations.count)
        } catch {
            return (0, 0)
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

    private static func borderTrimFractions(
        in image: UIImage,
        safetyInset: CGFloat = borderDetectionSafetyInset,
        limit: CGFloat = 0.0360
    ) -> BorderTrim {
        let maxDimension: CGFloat = 520
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let size = CGSize(
            width: max(1, floor(image.size.width * scale)),
            height: max(1, floor(image.size.height * scale))
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let sampleImage = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = sampleImage.cgImage else { return BorderTrim() }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 8, height > 8 else { return BorderTrim() }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return BorderTrim() }

        func paperFraction(side: Int, fraction: CGFloat) -> CGFloat {
            let sampleCount = 97
            let band = max(2, Int(CGFloat(min(width, height)) * 0.0035))
            var cleanBands = 0

            for sample in 0..<sampleCount {
                // Include the corners. Narrow coloured stripes often appear only
                // near one end of an edge, so centre-only sampling hides them.
                let along = 0.03 + 0.94 * CGFloat(sample) / CGFloat(sampleCount - 1)
                var lumas = [CGFloat]()
                var chromas = [CGFloat]()
                lumas.reserveCapacity(band)
                chromas.reserveCapacity(band)

                for offset in 0..<band {
                    let x: Int
                    let y: Int
                    switch side {
                    case 0:
                        x = Int(along * CGFloat(width - 1))
                        y = min(height - 1, Int(fraction * CGFloat(height)) + offset)
                    case 1:
                        x = max(0, width - 1 - Int(fraction * CGFloat(width)) - offset)
                        y = Int(along * CGFloat(height - 1))
                    case 2:
                        x = Int(along * CGFloat(width - 1))
                        y = max(0, height - 1 - Int(fraction * CGFloat(height)) - offset)
                    default:
                        x = min(width - 1, Int(fraction * CGFloat(width)) + offset)
                        y = Int(along * CGFloat(height - 1))
                    }
                    let index = (y * width + x) * 4
                    let red = CGFloat(pixels[index]) / 255
                    let green = CGFloat(pixels[index + 1]) / 255
                    let blue = CGFloat(pixels[index + 2]) / 255
                    lumas.append(0.2126 * red + 0.7152 * green + 0.0722 * blue)
                    chromas.append(max(red, max(green, blue)) - min(red, min(green, blue)))
                }

                // Use the weak tail of each short band. A mean lets a broad
                // brownish paper tint hide the very dark/cyan first pixels.
                lumas.sort()
                chromas.sort()
                let lowLuma = lumas[max(0, Int(CGFloat(lumas.count) * 0.10))]
                let highChroma = chromas[min(chromas.count - 1, Int(CGFloat(chromas.count) * 0.90))]
                if lowLuma >= 0.74 && highChroma <= 0.115 {
                    cleanBands += 1
                }
            }
            return CGFloat(cleanBands) / CGFloat(sampleCount)
        }

        func trimForSide(_ side: Int) -> CGFloat {
            let step: CGFloat = 0.0025
            let edgeScore = paperFraction(side: side, fraction: 0)
            if edgeScore >= 0.90 { return safetyInset }

            var fraction: CGFloat = step
            while fraction <= limit {
                if paperFraction(side: side, fraction: fraction) >= 0.90 {
                    return fraction + borderDetectionSafetyInset
                }
                fraction += step
            }
            return documentCameraMinimumInset
        }

        // paperFraction uses top-left image coordinates: side 0 scans from the
        // top edge inward and side 2 scans from the bottom edge inward.
        return BorderTrim(
            top: trimForSide(0),
            left: trimForSide(3),
            bottom: trimForSide(2),
            right: trimForSide(1)
        )
    }

    private static func minimumInsetQuad() -> CropQuad {
        let inset = documentCameraMinimumInset
        return CropQuad(
            topLeft: CGPoint(x: inset, y: inset),
            topRight: CGPoint(x: 1 - inset, y: inset),
            bottomLeft: CGPoint(x: inset, y: 1 - inset),
            bottomRight: CGPoint(x: 1 - inset, y: 1 - inset)
        )
    }

    private static func inset(_ quad: CropQuad, trim: BorderTrim) -> CropQuad {
        func mix(_ a: CGPoint, _ b: CGPoint, _ amount: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * amount, y: a.y + (b.y - a.y) * amount)
        }

        var topLeft = quad.topLeft
        var topRight = quad.topRight
        var bottomLeft = quad.bottomLeft
        var bottomRight = quad.bottomRight

        topLeft = mix(topLeft, quad.bottomLeft, trim.top)
        topRight = mix(topRight, quad.bottomRight, trim.top)
        bottomLeft = mix(bottomLeft, quad.topLeft, trim.bottom)
        bottomRight = mix(bottomRight, quad.topRight, trim.bottom)
        topLeft = mix(topLeft, topRight, trim.left)
        bottomLeft = mix(bottomLeft, bottomRight, trim.left)
        topRight = mix(topRight, topLeft, trim.right)
        bottomRight = mix(bottomRight, bottomLeft, trim.right)

        return CropQuad(
            topLeft: topLeft,
            topRight: topRight,
            bottomLeft: bottomLeft,
            bottomRight: bottomRight
        )
    }

    private static func normalizedArea(of quad: CropQuad) -> CGFloat {
        let points = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
        var area: CGFloat = 0
        for index in points.indices {
            let current = points[index]
            let next = points[(index + 1) % points.count]
            area += current.x * next.y - next.x * current.y
        }
        return abs(area) / 2
    }

    private static func quadCenter(_ quad: CropQuad) -> CGPoint {
        CGPoint(
            x: (quad.topLeft.x + quad.topRight.x + quad.bottomLeft.x + quad.bottomRight.x) / 4,
            y: (quad.topLeft.y + quad.topRight.y + quad.bottomLeft.y + quad.bottomRight.y) / 4
        )
    }
}

private struct OrientationScore {
    let turns: Int
    let observations: Int
    let score: Double
}

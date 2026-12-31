import Foundation
import UIKit
import Vision

enum AutoCropPurpose {
    case importedPhoto
    case documentCamera
}

enum AutoCropService {
    private static let documentCameraMinimumInset: CGFloat = 0.0160
    private static let borderDetectionSafetyInset: CGFloat = 0.0060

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
                // Vision occasionally returns a whole-frame rectangle whose
                // corners are flipped vertically. In top-left image coordinates
                // the top corners must sit above the bottom corners and the left
                // corners must precede the right corners; otherwise perspective
                // correction would mirror the page instead of cropping it.
                let verticalOrder = quad.topLeft.y + 0.02 < quad.bottomLeft.y
                    && quad.topRight.y + 0.02 < quad.bottomRight.y
                let horizontalOrder = quad.topLeft.x + 0.02 < quad.topRight.x
                    && quad.bottomLeft.x + 0.02 < quad.bottomRight.x
                guard verticalOrder, horizontalOrder else { return nil }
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
            // A low-confidence Vision rectangle can cover the whole frame,
            // including a dark table or coloured desk around the sheet. Probe
            // its four edges before committing: if a wide dirty border survives
            // a generous trim, locate the bright paper region directly instead.
            let probePage = ScanPage(
                imageFileName: "quad-probe",
                filter: .original,
                cropQuad: workingQuad
            )
            let probe = ImageProcessingService.render(
                page: probePage,
                original: image,
                maxDimension: 520,
                includeAnnotations: false
            )
            let probeTrim = borderTrimFractions(
                in: probe,
                safetyInset: 0,
                limit: 0.055,
                dirtyEdgeLimit: 0.055,
                fallback: 0
            )
            if probeTrim.maximum >= 0.042,
               let paperQuad = paperQuadFromBrightness(in: image),
               normalizedArea(of: paperQuad) >= 0.10 {
                workingQuad = paperQuad
            }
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
                limit: 0.0040,
                dirtyEdgeLimit: 0.0360,
                fallback: 0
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

        func evaluate(_ accurate: Bool) -> [(turns: Int, flipVertical: Bool, evidence: OrientationEvidence)] {
            candidateImages.map { candidate in
                let evidence = textOrientationScore(candidate.cg, orientation: .up, accurate: accurate)
                return (candidate.turns, candidate.flipVertical, evidence)
            }
        }

        func projected(_ rows: [(turns: Int, flipVertical: Bool, evidence: OrientationEvidence)])
            -> [(turns: Int, flipVertical: Bool, score: Double, observations: Int)] {
            rows.map { ($0.turns, $0.flipVertical, $0.evidence.score, $0.evidence.observations) }
        }

        var candidates = evaluate(false)
        let fastEvidence = candidates
        #if DEBUG
        print("ORIENTATION_SCORES " + projected(candidates).map {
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

        var decision = choose(projected(candidates))
        // Handwriting yields weak fast-recognition scores; re-evaluate all
        // eight candidates with the accurate recognizer before accepting a
        // no-change decision, a marginal winner, or a 180-degree decision.
        let fastProjection = projected(candidates)
        let baseline = fastProjection.first { $0.turns == 0 && !$0.flipVertical }?.score ?? 0
        let bestScore = fastProjection.map(\.score).max() ?? 0
        let needsHalfTurnReview = decision.rotationQuarterTurns == 2 && !decision.flipVertical
        if decision.score < 30 || bestScore < baseline * 1.50 || needsHalfTurnReview {
            candidates = evaluate(true)
            let accurateProjection = projected(candidates)
            #if DEBUG
            print("ORIENTATION_ACCURATE " + accurateProjection.map {
                "turns=\($0.turns) flipV=\($0.flipVertical) obs=\($0.observations) score=\($0.score)"
            }.joined(separator: " | "))
            print("ORIENT_FEATURES " + candidates
                .filter { !$0.flipVertical || $0.turns == 0 }
                .map { row in
                    String(format: "t=%d f=%d s=%.1f o=%d a=%.3f cjk=%d",
                           row.turns, row.flipVertical ? 1 : 0,
                           row.evidence.score, row.evidence.observations,
                           row.evidence.alignment, row.evidence.commonCJK)
                }
                .joined(separator: " | "))
            #endif
            decision = choose(accurateProjection)
            // Vision OCR is nearly invariant under 180-degree rotation for
            // numeric tables and faint handwriting. Resolve that ambiguity
            // with three independent orientation cues: common CJK character
            // hits, left/right line-alignment asymmetry, and fast-pass
            // observation gain.
            if decision.rotationQuarterTurns == 0 && !decision.flipVertical,
               let upright = candidates.first(where: { $0.turns == 0 && !$0.flipVertical })?.evidence,
               let halfTurn = candidates.first(where: { $0.turns == 2 && !$0.flipVertical })?.evidence,
               let fastUpright = fastEvidence.first(where: { $0.turns == 0 && !$0.flipVertical })?.evidence,
               let fastHalfTurn = fastEvidence.first(where: { $0.turns == 2 && !$0.flipVertical })?.evidence {
                let cjkGain = halfTurn.commonCJK >= upright.commonCJK + 2
                let alignmentGain = halfTurn.alignment > upright.alignment + 0.010
                let fastGain = fastHalfTurn.score > fastUpright.score * 1.25
                    && Double(fastHalfTurn.observations) > Double(max(1, fastUpright.observations)) * 1.15
                if cjkGain || alignmentGain || fastGain {
                    decision = PageOrientation(
                        rotationQuarterTurns: 2,
                        flipVertical: false,
                        score: halfTurn.score
                    )
                }
            }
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

    private struct OrientationEvidence {
        let score: Double
        let observations: Int
        let alignment: Double
        let commonCJK: Int
        let characters: String
    }

    private static let commonCJKCharacters: Set<Character> = Set("的一是不了在人有我他这个们中来上大为和国地到以说时要就出会可也你对生能而子那得于着下自之年过发后作里用道行所然家种事成方多经么去法学如都同现当没动面起看定天分还进好小部其些主样理心她本前开但因只从想实日军者意无力它与长把机十民第公此已工使情明性知全三又关点正业外将两高间由问很最重并物手应战向头文体政美相见被利什二等产或新己制身果加西斯月话合回特代内信表化老给世位次度门任常先海通教儿原东声提立及比员解水名真论处走义各入几口认条平系气题活尔更别打女变四神总何电数安少报才结反受目太量再感建务做接必场件计管期市直德资命山金指克许统区保至队形社便空决治展马科司五基眼书非则听白却界达光放强即像难且权思王象完设式色路记南品住告类求据程北边死张该交规万取拉格望觉术领共确传师观清今切院让识候带导争运笑飞风步改收根干造言联持组每济车亲极林服快办议往元英士证近失转夫令准布始怎呢存未远叫台单影具罗字爱击流备兵连调深商算质团集百需价花党华城石级整府离况亚请技际约示复病息究线似官火断精满支视消越器容照须九增研写称企功包片史委乎查轻易早曾除农找装广显吧李标谈吃图念引历首医局突专费号竟另周较注语仅考落青随选列武红响虽推势参希古众构房半节土投某案黑维革划敌致陈律足态护")

    private static func textOrientationScore(
        _ cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        accurate: Bool = false
    ) -> OrientationEvidence {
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
            let leftEdges = observations.map { Double($0.boundingBox.minX) }
            let rightEdges = observations.map { Double($0.boundingBox.maxX) }
            let leftSpread = standardDeviation(leftEdges)
            let rightSpread = standardDeviation(rightEdges)
            let commonCJK = characters.reduce(0) { $0 + (commonCJKCharacters.contains($1) ? 1 : 0) }
            return OrientationEvidence(
                score: score,
                observations: observations.count,
                alignment: rightSpread - leftSpread,
                commonCJK: commonCJK,
                characters: characters
            )
        } catch {
            return OrientationEvidence(score: 0, observations: 0, alignment: 0, commonCJK: 0, characters: "")
        }
    }

    private static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0.0) { $0 + pow($1 - mean, 2) } / Double(values.count)
        return sqrt(variance)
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
        limit: CGFloat = 0.0240,
        dirtyEdgeLimit: CGFloat = 0.0360,
        fallback: CGFloat = documentCameraMinimumInset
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
                // Warm paper and soft edge shading are still paper, not a dark
                // border. Require a clearly dark or strongly coloured outer band
                // before spending the deeper dirty-edge trim budget.
                if lowLuma >= 0.70 && highChroma <= 0.135 {
                    cleanBands += 1
                }
            }
            return CGFloat(cleanBands) / CGFloat(sampleCount)
        }

        func trimForSide(_ side: Int) -> CGFloat {
            let step: CGFloat = 0.0025
            let edgeScore = paperFraction(side: side, fraction: 0)
            if edgeScore >= 0.90 { return safetyInset }
            // A visibly dark or colored outer band is background, not paper
            // content, so allow a deeper trim on that side only. Clean paper
            // edges keep the tight cap to preserve handwriting near the border.
            let effectiveLimit = edgeScore < 0.50 ? max(limit, dirtyEdgeLimit) : limit

            var fraction: CGFloat = step
            while fraction <= effectiveLimit {
                if paperFraction(side: side, fraction: fraction) >= 0.90 {
                    return fraction + borderDetectionSafetyInset
                }
                fraction += step
            }
            return fallback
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

    /// Fallback document locator for photos where Vision locks onto the desk or
    /// the whole frame. Otsu thresholding on a 520 px luminance thumbnail plus
    /// the longest bright row/column runs recovers the sheet rectangle without
    /// relying on a low-confidence rectangle observation.
    private static func paperQuadFromBrightness(in image: UIImage) -> CropQuad? {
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
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = sample.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 16, height > 16 else { return nil }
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
        guard rendered else { return nil }

        var luma = [Double](repeating: 0, count: width * height)
        var histogram = [Int](repeating: 0, count: 64)
        for index in 0..<(width * height) {
            let offset = index * 4
            let red = Double(pixels[offset]) / 255
            let green = Double(pixels[offset + 1]) / 255
            let blue = Double(pixels[offset + 2]) / 255
            let value = 0.2126 * red + 0.7152 * green + 0.0722 * blue
            luma[index] = value
            let bin = min(63, max(0, Int(value * 64)))
            histogram[bin] += 1
        }

        let total = width * height
        var countLow = 0
        var countHigh = total
        var sumLow = 0.0
        var sumHigh = histogram.enumerated().reduce(0.0) {
            $0 + Double($1.offset) * Double($1.element)
        }
        var bestBetween = -1.0
        var otsu = 0.52
        for bin in 0..<63 {
            countLow += histogram[bin]
            countHigh -= histogram[bin]
            sumLow += Double(bin) * Double(histogram[bin])
            sumHigh -= Double(bin) * Double(histogram[bin])
            guard countLow > 0, countHigh > 0 else { continue }
            let meanLow = sumLow / Double(countLow)
            let meanHigh = sumHigh / Double(countHigh)
            let between = Double(countLow * countHigh) * (meanLow - meanHigh) * (meanLow - meanHigh)
            if between > bestBetween {
                bestBetween = between
                otsu = (Double(bin) + 0.5) / 64.0
            }
        }
        let threshold = min(max(otsu, 0.52), 0.78)

        func longestRun(_ values: [Double], minimum: Double) -> (Int, Int)? {
            var best: (Int, Int)? = nil
            var start = -1
            for index in 0...values.count {
                let on = index < values.count && values[index] >= minimum
                if on && start < 0 {
                    start = index
                } else if !on && start >= 0 {
                    let end = index - 1
                    let currentSpan = end - start
                    let bestSpan = best.map { $0.1 - $0.0 } ?? -1
                    if currentSpan > bestSpan {
                        best = (start, end)
                    }
                    start = -1
                }
            }
            return best
        }

        var rowFractions = [Double](repeating: 0, count: height)
        var colFractions = [Double](repeating: 0, count: width)
        for y in 0..<height {
            var count = 0
            for x in 0..<width {
                if luma[y * width + x] >= threshold {
                    count += 1
                    colFractions[x] += 1
                }
            }
            rowFractions[y] = Double(count) / Double(width)
        }
        for x in 0..<width {
            colFractions[x] /= Double(height)
        }
        guard let rows = longestRun(rowFractions, minimum: 0.45),
              let cols = longestRun(colFractions, minimum: 0.45),
              rows.1 - rows.0 >= height / 4,
              cols.1 - cols.0 >= width / 4 else { return nil }
        let left = Double(cols.0) / Double(width)
        let right = Double(cols.1 + 1) / Double(width)
        let top = Double(rows.0) / Double(height)
        let bottom = Double(rows.1 + 1) / Double(height)
        return CropQuad(
            topLeft: CGPoint(x: CGFloat(left), y: CGFloat(top)),
            topRight: CGPoint(x: CGFloat(right), y: CGFloat(top)),
            bottomLeft: CGPoint(x: CGFloat(left), y: CGFloat(bottom)),
            bottomRight: CGPoint(x: CGFloat(right), y: CGFloat(bottom))
        ).clamped()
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

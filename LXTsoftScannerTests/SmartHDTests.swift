import XCTest
import UIKit
import Vision
@testable import LXTsoftScanner

final class SmartHDTests: XCTestCase {
    private enum ReferenceProfile: String {
        case warmColor
        case whiteBackground
    }

    private struct GoldenCase {
        let id: String
        let fixture: String
        let reference: String
        let profile: ReferenceProfile
    }

    // These pairs come directly from the reference App's exported PDFs:
    // 1.pdf = warm colour enhancement; 3.pdf = white-background enhancement.
    private let goldenCases: [GoldenCase] = [
        .init(id: "warm-p1-notes", fixture: "real_06_notes.jpg", reference: "golden_warm_p1.jpg", profile: .warmColor),
        .init(id: "warm-p2-table", fixture: "real_05_table.jpg", reference: "golden_warm_p2.jpg", profile: .warmColor),
        .init(id: "warm-p3-red-notes", fixture: "real_04_notes.jpg", reference: "golden_warm_p3.jpg", profile: .warmColor),
        .init(id: "warm-p4-print", fixture: "real_01_table.jpg", reference: "golden_warm_p4.jpg", profile: .warmColor),
        .init(id: "warm-p5-sideways", fixture: "real_02_signatures.jpg", reference: "golden_warm_p5.jpg", profile: .warmColor),
        .init(id: "white-p1-notes", fixture: "real_06_notes.jpg", reference: "golden_white_p1.jpg", profile: .whiteBackground),
        .init(id: "white-p2-table", fixture: "real_05_table.jpg", reference: "golden_white_p2.jpg", profile: .whiteBackground),
        .init(id: "white-p3-red-notes", fixture: "real_04_notes.jpg", reference: "golden_white_p3.jpg", profile: .whiteBackground),
        .init(id: "white-p4-print", fixture: "real_01_table.jpg", reference: "golden_white_p4.jpg", profile: .whiteBackground),
        .init(id: "white-p5-sideways", fixture: "real_02_signatures.jpg", reference: "golden_white_p5.jpg", profile: .whiteBackground),
        .init(id: "white-p6-sideways", fixture: "real_03_rotation.jpg", reference: "golden_white_p6.jpg", profile: .whiteBackground)
    ]

    func testSmartHDPreservesTextAndProducesCleanBackground() throws {
        let source = makeSyntheticPage()
        let output = ImageProcessingService.render(
            filter: .smartHD,
            original: source,
            maxDimension: 1600
        )

        let metrics = try ImageMetrics(image: output)
        print("SmartHD synthetic metrics: mean=\(metrics.mean) stddev=\(metrics.standardDeviation) dark=\(metrics.darkRatio)")

        XCTAssertGreaterThanOrEqual(output.size.width, 1)
        XCTAssertGreaterThanOrEqual(output.size.height, 1)
        XCTAssertGreaterThan(metrics.mean, 210, "SmartHD should brighten the paper background")
        XCTAssertLessThan(metrics.mean, 254.5, "SmartHD must not erase the entire page")
        XCTAssertGreaterThan(metrics.standardDeviation, 18, "Text and annotations must remain visible")
        XCTAssertGreaterThan(metrics.darkRatio, 0.002, "Dark strokes must remain after processing")

        attach(output, name: "smart-hd-synthetic.jpg")
    }

    func testSmartHDDoesNotBlankHighResolutionJPEG() throws {
        let source = makeHighResolutionJPEGPage()
        let output = ImageProcessingService.render(
            filter: .smartHD,
            original: source,
            maxDimension: 2400
        )

        let metrics = try ImageMetrics(image: output)
        print("SmartHD high-res JPEG metrics: mean=\(metrics.mean) stddev=\(metrics.standardDeviation) dark=\(metrics.darkRatio)")

        XCTAssertGreaterThanOrEqual(output.size.width, 1)
        XCTAssertGreaterThanOrEqual(output.size.height, 1)
        XCTAssertLessThan(metrics.mean, 253.5, "Real-size camera JPEGs must not become a blank page")
        XCTAssertGreaterThan(metrics.standardDeviation, 20, "Text must remain visible on high-resolution input")
        XCTAssertGreaterThan(metrics.darkRatio, 0.001, "Dark text pixels must survive enhancement")
    }

    func testRealDeviceMirrorSamplesOrientation() throws {
        let samples: [(file: String, turns: Int, flip: Bool)] = [
            ("real_vflip_cable_table.jpg", 0, true),
            ("real_hflip_handwriting.jpg", 2, true)
        ]
        for sample in samples {
            let image = try loadImage(named: sample.file, subdirectory: "Fixtures")
            let orientation = AutoCropService.recommendedPageOrientation(for: image)
            print(String(
                format: "REAL_ORIENTATION id=%@ turns=%d flipV=%d score=%.2f",
                sample.file,
                orientation.rotationQuarterTurns,
                orientation.flipVertical ? 1 : 0,
                orientation.score
            ))
            XCTAssertEqual(orientation.rotationQuarterTurns, sample.turns, "\(sample.file): rotation")
            XCTAssertEqual(orientation.flipVertical, sample.flip, "\(sample.file): vertical mirror")
        }
    }

    func testEightOrientationMatrixOnTableAndHandwriting() throws {
        let tableCases: [(file: String, turns: Int, flip: Bool)] = [
            ("orient_table_r0.jpg", 0, false),
            ("orient_table_r90.jpg", 3, false),
            ("orient_table_r180.jpg", 2, false),
            ("orient_table_r270.jpg", 1, false),
            ("orient_table_v_r0.jpg", 0, true),
            ("orient_table_v_r90.jpg", 3, true),
            ("orient_table_v_r180.jpg", 2, true),
            ("orient_table_v_r270.jpg", 1, true)
        ]
        let noteCases: [(file: String, turns: Int, flip: Bool)] = [
            ("orient_notes_r180.jpg", 2, false),
            ("orient_notes_v_r0.jpg", 0, true),
            ("orient_notes_v_r180.jpg", 2, true),
            ("real_handwritten_rot180_output.jpg", 2, false)
        ]
        for (prefix, cases) in [("TABLE", tableCases), ("NOTES", noteCases)] {
            for sample in cases {
                let image = try loadImage(named: sample.file, subdirectory: "Fixtures")
                let orientation = AutoCropService.recommendedPageOrientation(for: image)
                print(String(
                    format: "ORIENT_MATRIX %@ id=%@ turns=%d flipV=%d score=%.2f expect=%d/%d",
                    prefix, sample.file,
                    orientation.rotationQuarterTurns,
                    orientation.flipVertical ? 1 : 0,
                    orientation.score,
                    sample.turns,
                    sample.flip ? 1 : 0
                ))
                XCTAssertEqual(
                    orientation.rotationQuarterTurns,
                    sample.turns,
                    "\(sample.file): rotation quarter turns"
                )
                XCTAssertEqual(
                    orientation.flipVertical,
                    sample.flip,
                    "\(sample.file): vertical flip"
                )
            }
        }
    }

    // Color enhancement uses the same illumination normalization as Smart HD,
    // so it is exercised through the real auto-crop pipeline before edge checks.
    func testColorFilterPreservesWarmPaperWithCleanEdges() throws {
        let source = try loadImage(named: "real_06_notes.jpg", subdirectory: "Fixtures")
        let quad = try XCTUnwrap(
            AutoCropService.autoCropQuad(in: source, purpose: .importedPhoto),
            "Imported photo must yield a document crop"
        )
        let corrected = AutoCropService.correctedImage(source, quad: quad)
        let output = ImageProcessingService.render(filter: .color, original: corrected, maxDimension: 1600)
        let metrics = try ImageMetrics(image: output)
        let edge = edgeColorMetrics(output)
        print(String(
            format: "COLOR_FILTER mean=%.2f paperChroma=%.2f yellow=%.2f edgeLuma=%.3f edgeChroma=%.3f",
            metrics.mean, metrics.paperChroma, metrics.paperYellowBias, edge.luma, edge.chroma
        ))
        XCTAssertGreaterThan(metrics.paperChroma, 8.0, "Color filter must retain warm paper tone")
        XCTAssertGreaterThan(metrics.paperYellowBias, 7.0, "Color filter must not bleach paper to white")
        XCTAssertGreaterThan(edge.luma, 0.72, "Color filter must keep clean edges")
        XCTAssertLessThan(edge.chroma, 0.16, "Color filter must not leave colored fringes")
        attach(output, name: "color-preserved-paper.jpg")
    }

    func testRenderKeepsUprightPageUpright() throws {
        let source = try loadImage(named: "real_01_table.jpg", subdirectory: "Fixtures")
        let base = ImageProcessingService.normalized(source)
        let orientation = AutoCropService.recommendedPageOrientation(for: base)
        print(String(
            format: "RENDER_ORIENTATION turns=%d flipV=%d score=%.2f",
            orientation.rotationQuarterTurns,
            orientation.flipVertical ? 1 : 0,
            orientation.score
        ))
        XCTAssertFalse(orientation.flipVertical, "Upright pages must not be mirrored")
        XCTAssertEqual(orientation.rotationQuarterTurns, 0)
    }

    func testVerticallyMirroredPageIsDetectedAndCorrected() throws {
        let mirrored = try loadImage(named: "mirrored_real_01_table.jpg", subdirectory: "Fixtures")
        let orientation = AutoCropService.recommendedPageOrientation(for: mirrored)
        print(String(
            format: "VERTICAL_MIRROR turns=%d flipV=%d score=%.2f",
            orientation.rotationQuarterTurns,
            orientation.flipVertical ? 1 : 0,
            orientation.score
        ))
        XCTAssertTrue(
            orientation.flipVertical,
            "Vertically mirrored camera pages must be detected and flipped"
        )
        XCTAssertEqual(orientation.rotationQuarterTurns, 0)

        let page = ScanPage(
            imageFileName: "mirrored-page",
            filter: .original,
            rotationQuarterTurns: orientation.rotationQuarterTurns,
            flipVertical: orientation.flipVertical
        )
        let restored = ImageProcessingService.render(
            page: page,
            original: mirrored,
            maxDimension: 1400,
            includeAnnotations: false
        )
        let upright = try loadImage(named: "real_01_table.jpg", subdirectory: "Fixtures")
        let uprightPage = ScanPage(
            imageFileName: "upright-page",
            filter: .original,
            rotationQuarterTurns: 0,
            flipVertical: false
        )
        let uprightRender = ImageProcessingService.render(
            page: uprightPage,
            original: upright,
            maxDimension: 1400,
            includeAnnotations: false
        )
        let before = recognizedCharacterCount(mirrored)
        let after = recognizedCharacterCount(restored)
        let expected = recognizedCharacterCount(uprightRender)
        print("VERTICAL_MIRROR_OCR before=\(before) after=\(after) uprightRender=\(expected)")
        XCTAssertGreaterThan(after, 100, "Flipped page must become readable")
        XCTAssertGreaterThanOrEqual(
            after,
            Int(Double(expected) * 0.85),
            "Corrected mirror page must match upright rendering readability"
        )
        attach(restored, name: "vertical-mirror-restored.jpg")
    }

    private func recognizedCharacterCount(_ image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return 0 }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.minimumTextHeight = 0.004
        try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        return (request.results ?? []).reduce(0) { total, observation in
            total + (observation.topCandidates(1).first?.string.count ?? 0)
        }
    }

    func testSmartHDMatchesReferenceGoldenSamples() throws {
        for item in goldenCases {
            let source = try loadImage(named: item.fixture, subdirectory: "Fixtures")
            let reference = try loadImage(named: item.reference, subdirectory: "GoldenSmartHD")
            let upright = ImageProcessingService.normalized(source)
            let quad = try XCTUnwrap(
                AutoCropService.detectQuad(in: upright),
                "\(item.id): auto-crop failed on the golden input"
            )
            let cropped = AutoCropService.correctedImage(upright, quad: quad)
            let rotation = AutoCropService.recommendedRotation(for: cropped, allowsHalfTurn: false)
            let page = ScanPage(
                imageFileName: item.fixture,
                filter: .smartHD,
                rotationQuarterTurns: rotation,
                cropQuad: .full
            )
            let profile: SmartHDProfile = item.profile == .warmColor ? .warmColor : .whiteBackground
            let output = ImageProcessingService.render(
                page: page,
                original: cropped,
                maxDimension: 3300,
                smartHDProfile: profile
            )

            let actual = try ImageMetrics(image: output)
            let target = try ImageMetrics(image: reference)
            let score = actual.referenceScore(against: target, profile: item.profile.rawValue)

            let line = String(
                format: "GOLDEN_CASE id=%@ profile=%@ score=%.3f size=%.0fx%.0f refSize=%.0fx%.0f mean=%.2f refMean=%.2f p05=%.2f refP05=%.2f p50=%.2f refP50=%.2f p95=%.2f refP95=%.2f std=%.2f refStd=%.2f dark180=%.4f refDark180=%.4f nearWhite=%.4f refNearWhite=%.4f chroma=%.2f refChroma=%.2f yellow=%.2f refYellow=%.2f edge=%.2f refEdge=%.2f red=%.4f refRed=%.4f",
                item.id,
                item.profile.rawValue,
                score,
                output.size.width,
                output.size.height,
                reference.size.width,
                reference.size.height,
                actual.mean,
                target.mean,
                actual.p05,
                target.p05,
                actual.p50,
                target.p50,
                actual.p95,
                target.p95,
                actual.standardDeviation,
                target.standardDeviation,
                actual.darkRatio180,
                target.darkRatio180,
                actual.nearWhiteRatio,
                target.nearWhiteRatio,
                actual.paperChroma,
                target.paperChroma,
                actual.paperYellowBias,
                target.paperYellowBias,
                actual.edgeEnergy,
                target.edgeEnergy,
                actual.redInkRatio,
                target.redInkRatio
            )
            print(line)

            XCTAssertGreaterThanOrEqual(
                max(output.size.width, output.size.height),
                2350,
                "\(item.id): Smart HD output resolution collapsed"
            )

            let actualAspect = output.size.width / output.size.height
            let referenceAspect = reference.size.width / reference.size.height
            XCTAssertLessThanOrEqual(
                abs(actualAspect - referenceAspect),
                0.14,
                "\(item.id): crop/orientation differs from the reference export"
            )
            XCTAssertEqual(
                actualAspect > 1,
                referenceAspect > 1,
                "\(item.id): output orientation differs from the reference"
            )

            // Histogram-similarity tolerances only; quality gates below remain strict.
            let meanTolerance = item.profile == .warmColor ? 14.0 : 11.0
            XCTAssertLessThanOrEqual(
                abs(actual.mean - target.mean),
                meanTolerance,
                "\(item.id): overall paper brightness moved away from the reference App"
            )

            if item.profile == .warmColor {
                XCTAssertLessThanOrEqual(
                    abs(actual.p50 - target.p50),
                    18.0,
                    "\(item.id): warm-paper median drifted away from the reference App"
                )
                XCTAssertLessThanOrEqual(
                    actual.nearWhiteRatio,
                    max(target.nearWhiteRatio + 0.08, 0.075),
                    "\(item.id): warm colour paper was incorrectly flattened to white"
                )
                XCTAssertLessThanOrEqual(
                    abs(actual.paperChroma - target.paperChroma),
                    8.0,
                    "\(item.id): warm paper colour is materially different"
                )
                XCTAssertLessThanOrEqual(
                    abs(actual.paperYellowBias - target.paperYellowBias),
                    8.0,
                    "\(item.id): warm paper tint is materially different"
                )
            } else {
                XCTAssertGreaterThanOrEqual(
                    actual.p50,
                    min(248.0, target.p50 - 5.0),
                    "\(item.id): white-background export did not clean the paper"
                )
                XCTAssertGreaterThanOrEqual(
                    actual.nearWhiteRatio,
                    target.nearWhiteRatio * 0.80,
                    "\(item.id): white-background paper is too grey"
                )
                XCTAssertLessThanOrEqual(
                    actual.paperChroma,
                    max(4.0, target.paperChroma + 2.5),
                    "\(item.id): white-background paper retains a colour cast"
                )
                XCTAssertLessThanOrEqual(
                    actual.paperYellowBias,
                    max(3.0, target.paperYellowBias + 2.0),
                    "\(item.id): white-background paper retains a yellow cast"
                )
            }

            let white = item.profile == .whiteBackground
            XCTAssertGreaterThanOrEqual(
                actual.standardDeviation,
                target.standardDeviation * (white ? 0.72 : 0.58),
                "\(item.id): tonal detail was crushed"
            )
            XCTAssertLessThanOrEqual(
                actual.standardDeviation,
                target.standardDeviation * (white ? 1.50 : 1.80) + (white ? 2.0 : 3.0),
                "\(item.id): over-processing produced excess contrast/noise"
            )
            XCTAssertGreaterThanOrEqual(
                actual.darkRatio180,
                target.darkRatio180 * (white ? 0.88 : 0.52) - 0.001,
                "\(item.id): ink, pencil, or fine print retention dropped below the reference"
            )
            XCTAssertLessThanOrEqual(
                actual.darkRatio180,
                target.darkRatio180 * (white ? 1.35 : 2.0) + (white ? 0.015 : 0.045),
                "\(item.id): black level was crushed far below the reference"
            )
            XCTAssertGreaterThanOrEqual(
                actual.edgeEnergy,
                target.edgeEnergy * (white ? 0.88 : 0.55) - 0.05,
                "\(item.id): table rules and glyph edges were softened excessively"
            )
            XCTAssertLessThanOrEqual(
                actual.edgeEnergy,
                target.edgeEnergy * (white ? 1.50 : 2.60) + 0.5,
                "\(item.id): sharpening introduced halos or excessive edge energy"
            )

            if item.id.contains("red-notes") {
                XCTAssertGreaterThanOrEqual(
                    actual.redInkRatio,
                    target.redInkRatio * (white ? 0.70 : 0.50) - 0.001,
                    "\(item.id): red/blue pen annotations lost saturation or density"
                )
            }

            attach(output, name: "\(item.id)-actual.jpg")
        }
    }

    func testCameraAutoCropRemovesResidualColoredEdges() throws {
        let size = CGSize(width: 1000, height: 1400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let source = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(red: 0.015, green: 0.30, blue: 0.34, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            UIColor(red: 0.03, green: 0.55, blue: 0.61, alpha: 1).setStroke()
            context.setLineWidth(14)
            for index in 0..<8 {
                let y = CGFloat(index) * 190 + 40
                context.move(to: CGPoint(x: 0, y: y))
                context.addLine(to: CGPoint(x: size.width, y: y + 95))
                context.strokePath()
            }

            UIColor.black.withAlphaComponent(0.28).setFill()
            context.fill(CGRect(x: 66, y: 86, width: 890, height: 1244))
            UIColor(red: 0.985, green: 0.98, blue: 0.955, alpha: 1).setFill()
            context.fill(CGRect(x: 48, y: 68, width: 904, height: 1264))

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 16
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .regular),
                .foregroundColor: UIColor(white: 0.08, alpha: 1),
                .paragraphStyle: paragraph
            ]
            let text = String(repeating: "LXTsoft 高清扫描边界测试\n简体中文 English OCR\n", count: 18) as NSString
            text.draw(
                in: CGRect(x: 128, y: 150, width: 735, height: 1070),
                withAttributes: attributes
            )
        }

        let quad = try XCTUnwrap(
            AutoCropService.autoCropQuad(in: source, purpose: .documentCamera),
            "Camera pages with a residual background band must be cropped again"
        )
        let corrected = AutoCropService.correctedImage(source, quad: quad)
        let output = ImageProcessingService.render(filter: .smartHD, original: corrected, maxDimension: 4032)
        let edge = edgeColorMetrics(output)
        print(String(format: "Camera crop edge luma=%.3f chroma=%.3f aspect=%.3f", edge.luma, edge.chroma, output.size.width / output.size.height))

        XCTAssertGreaterThan(edge.luma, 0.72, "Colored/dark background was left along the output edges")
        XCTAssertLessThan(edge.chroma, 0.16, "Colored fringe was left along the output edges")
        XCTAssertLessThan(abs(output.size.width / output.size.height - 904.0 / 1264.0), 0.055)
        attach(output, name: "camera-crop-colored-border.jpg")
    }

    func testDocumentCameraFallbackStillInsetsFrameFillingCapture() throws {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let source = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(red: 0.02, green: 0.48, blue: 0.56, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.992, green: 0.99, blue: 0.975, alpha: 1).setFill()
            context.fill(CGRect(x: 10, y: 10, width: size.width - 20, height: size.height - 20))
        }

        let quad = try XCTUnwrap(
            AutoCropService.autoCropQuad(in: source, purpose: .documentCamera),
            "A frame-filling camera page must still receive edge cleanup"
        )
        XCTAssertGreaterThanOrEqual(quad.topLeft.x, 0.0059)
        XCTAssertGreaterThanOrEqual(quad.topLeft.y, 0.0059)
        XCTAssertLessThanOrEqual(quad.bottomRight.x, 0.9941)
        XCTAssertLessThanOrEqual(quad.bottomRight.y, 0.9941)

        let output = AutoCropService.correctedImage(source, quad: quad)
        let edge = edgeColorMetrics(output)
        XCTAssertGreaterThan(edge.luma, 0.82)
        XCTAssertLessThan(edge.chroma, 0.12)
        attach(output, name: "camera-crop-fallback.jpg")
    }

    func testRealDocumentCameraCaptureHasNoDarkOrColoredFringe() throws {
        let source = try loadImage(named: "camera_border_real.jpg", subdirectory: "GoldenSmartHD")
        let quad = try XCTUnwrap(
            AutoCropService.autoCropQuad(in: source, purpose: .documentCamera),
            "The real camera capture must produce a cleaned crop"
        )
        let corrected = AutoCropService.correctedImage(source, quad: quad)
        let output = ImageProcessingService.render(filter: .smartHD, original: corrected, maxDimension: 1600)
        let edge = edgeWorstColorMetrics(output)
        let sourceEdge = edgeWorstColorMetrics(source)
        let correctedEdge = edgeWorstColorMetrics(corrected)
        print(String(format: "REAL_EDGE quad=%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f source=%.3f/%.3f corrected=%.3f/%.3f output=%.3f/%.3f sizes=%.0fx%.0f,%.0fx%.0f,%.0fx%.0f",
            quad.topLeft.x, quad.topLeft.y, quad.topRight.x, quad.topRight.y,
            quad.bottomLeft.x, quad.bottomLeft.y, quad.bottomRight.x, quad.bottomRight.y,
            sourceEdge.luma, sourceEdge.chroma, correctedEdge.luma, correctedEdge.chroma,
            edge.luma, edge.chroma,
            source.size.width, source.size.height,
            corrected.size.width, corrected.size.height,
            output.size.width, output.size.height))
        print(String(format: "Real capture worst edge luma=%.3f chroma=%.3f", edge.luma, edge.chroma))
        print("REAL_EDGE_PROFILE source=" + edgeProfile(source))
        print("REAL_EDGE_PROFILE corrected=" + edgeProfile(corrected))
        print("REAL_EDGE_PROFILE output=" + edgeProfile(output))
        XCTAssertGreaterThan(edge.luma, 0.72, "Dark camera fringe remains on the real capture")
        XCTAssertLessThan(edge.chroma, 0.14, "Colored camera fringe remains on the real capture")
        attach(output, name: "camera-border-real-build8.jpg")
    }

    func testWatermarkRemovalReconstructsBrushedBand() throws {
        let size = CGSize(width: 220, height: 150)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let source = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(red: 0.94, green: 0.95, blue: 0.92, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 24),
                .foregroundColor: UIColor(red: 0.74, green: 0.12, blue: 0.10, alpha: 1)
            ]
            let text = "WATERMARK" as NSString
            let textSize = text.size(withAttributes: attributes)
            text.draw(
                at: CGPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2),
                withAttributes: attributes
            )
        }
        let output = try WatermarkRemovalService.remove(
            from: source,
            strokes: [
                WatermarkRemovalStroke(
                    points: [CGPoint(x: 0.10, y: 0.50), CGPoint(x: 0.90, y: 0.50)],
                    widthFraction: 0.30
                )
            ]
        )

        let metrics = try ImageMetrics(image: output)
        print("Watermark removal metrics: mean=\(metrics.mean) dark=\(metrics.darkRatio)")
        XCTAssertGreaterThan(metrics.mean, 225, "The brushed red watermark band should be replaced by surrounding paper colour")
        XCTAssertLessThan(metrics.darkRatio, 0.02, "The synthetic watermark must be substantially reduced")
        attach(output, name: "watermark-removal-synthetic.jpg")
    }

    private func edgeColorMetrics(_ image: UIImage) -> (luma: CGFloat, chroma: CGFloat) {
        let maxDimension: CGFloat = 420
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = sample.cgImage else { return (0, 1) }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        let band = max(1, Int(CGFloat(min(width, height)) * 0.008))
        var lumaTotal: CGFloat = 0
        var chromaTotal: CGFloat = 0
        var count = 0
        for sampleIndex in 0..<121 {
            let along = 0.16 + 0.68 * CGFloat(sampleIndex) / 120.0
            for offset in 0..<band {
                let positions = [
                    (Int(along * CGFloat(width - 1)), min(height - 1, offset)),
                    (Int(along * CGFloat(width - 1)), max(0, height - 1 - offset)),
                    (min(width - 1, offset), Int(along * CGFloat(height - 1))),
                    (max(0, width - 1 - offset), Int(along * CGFloat(height - 1)))
                ]
                for (x, y) in positions {
                    let index = (y * width + x) * 4
                    let red = CGFloat(pixels[index]) / 255
                    let green = CGFloat(pixels[index + 1]) / 255
                    let blue = CGFloat(pixels[index + 2]) / 255
                    lumaTotal += 0.2126 * red + 0.7152 * green + 0.0722 * blue
                    chromaTotal += max(red, max(green, blue)) - min(red, min(green, blue))
                    count += 1
                }
            }
        }
        guard count > 0 else { return (0, 1) }
        return (lumaTotal / CGFloat(count), chromaTotal / CGFloat(count))
    }

    private func edgeWorstColorMetrics(_ image: UIImage) -> (luma: CGFloat, chroma: CGFloat) {
        let maxDimension: CGFloat = 520
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = sample.cgImage else { return (0, 1) }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        let band = max(2, Int(CGFloat(min(width, height)) * 0.008))
        var lumas = [CGFloat]()
        var chromas = [CGFloat]()
        for sampleIndex in 0..<97 {
            let along = 0.03 + 0.94 * CGFloat(sampleIndex) / 96.0
            for offset in 0..<band {
                let positions = [
                    (Int(along * CGFloat(width - 1)), min(height - 1, offset)),
                    (Int(along * CGFloat(width - 1)), max(0, height - 1 - offset)),
                    (min(width - 1, offset), Int(along * CGFloat(height - 1))),
                    (max(0, width - 1 - offset), Int(along * CGFloat(height - 1)))
                ]
                for (x, y) in positions {
                    let index = (y * width + x) * 4
                    let red = CGFloat(pixels[index]) / 255
                    let green = CGFloat(pixels[index + 1]) / 255
                    let blue = CGFloat(pixels[index + 2]) / 255
                    lumas.append(0.2126 * red + 0.7152 * green + 0.0722 * blue)
                    chromas.append(max(red, max(green, blue)) - min(red, min(green, blue)))
                }
            }
        }
        lumas.sort()
        chromas.sort()
        guard !lumas.isEmpty else { return (0, 1) }
        return (
            lumas[max(0, Int(CGFloat(lumas.count) * 0.10))],
            chromas[min(chromas.count - 1, Int(CGFloat(chromas.count) * 0.90))]
        )
    }

    private func edgeProfile(_ image: UIImage) -> String {
        let maxDimension: CGFloat = 520
        let longest = max(image.size.width, image.size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let sample = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = sample.cgImage else { return "n/a" }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        func luma(_ x: Int, _ y: Int) -> Double {
            let i = (y * width + x) * 4
            return (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])) / 255.0
        }
        let midX = width / 2
        let midY = height / 2
        let top = (0..<6).map { String(format: "%.2f", luma(midX, $0 * 2)) }
        let bottom = (0..<6).map { String(format: "%.2f", luma(midX, height - 1 - $0 * 2)) }
        let left = (0..<6).map { String(format: "%.2f", luma($0 * 2, midY)) }
        let right = (0..<6).map { String(format: "%.2f", luma(width - 1 - $0 * 2, midY)) }
        return "T[\(top.joined(separator: ","))] B[\(bottom.joined(separator: ","))] L[\(left.joined(separator: ","))] R[\(right.joined(separator: ","))]"
    }

    private func loadImage(named name: String, subdirectory: String) throws -> UIImage {
        let url = try fixtureURL(name, subdirectory: subdirectory)
        guard let image = UIImage(data: try Data(contentsOf: url)) else {
            throw NSError(
                domain: "SmartHDTests.fixture",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Unable to decode \(name)"]
            )
        }
        return image
    }

    private func fixtureURL(_ name: String, subdirectory: String? = nil) throws -> URL {
        let bundle = Bundle(for: SmartHDTests.self)
        var candidates: [URL?] = [bundle.url(forResource: name, withExtension: nil)]
        if let subdirectory {
            candidates.append(bundle.url(forResource: name, withExtension: nil, subdirectory: subdirectory))
            candidates.append(
                bundle.url(
                    forResource: (name as NSString).deletingPathExtension,
                    withExtension: (name as NSString).pathExtension,
                    subdirectory: subdirectory
                )
            )
        }
        if let url = candidates.compactMap({ $0 }).first {
            return url
        }
        throw NSError(
            domain: "SmartHDTests.fixture",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Missing fixture \(name) in \(bundle.bundlePath)"]
        )
    }

    private func attach(_ image: UIImage, name: String) {
        guard let data = image.jpegData(compressionQuality: 0.88) else { return }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.jpeg")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // Also write to the host app's Documents so CI exports review images
        // even when the .xcresult bundle is not locally decompressible.
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let directory = documents.appendingPathComponent("SmartHDArtifacts", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
    }

    private func makeHighResolutionJPEGPage() -> UIImage {
        let size = CGSize(width: 3024, height: 4032)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            UIColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let shadowGradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(white: 0.80, alpha: 1).cgColor,
                    UIColor(white: 1.00, alpha: 1).cgColor
                ] as CFArray,
                locations: [0, 0.48]
            )!
            context.drawLinearGradient(
                shadowGradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: size.width, y: size.height),
                options: []
            )

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 22
            let bodyAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 62, weight: .regular),
                .foregroundColor: UIColor(white: 0.05, alpha: 1),
                .paragraphStyle: paragraph
            ]
            let body = String(
                repeating: "LXTsoft 全能扫描 Smart HD\n简体中文 English OCR 2026\n",
                count: 30
            )
            (body as NSString).draw(
                in: CGRect(x: 180, y: 180, width: 2680, height: 3650),
                withAttributes: bodyAttributes
            )

            UIColor(red: 0.12, green: 0.34, blue: 0.78, alpha: 1).setStroke()
            context.setLineWidth(26)
            for index in 0..<8 {
                let y = CGFloat(920 + index * 330)
                context.move(to: CGPoint(x: 260, y: y))
                context.addLine(to: CGPoint(x: 2750, y: y + 84))
                context.strokePath()
            }

            UIColor(red: 0.82, green: 0.13, blue: 0.14, alpha: 1).setStroke()
            context.setLineWidth(32)
            context.move(to: CGPoint(x: 250, y: 3350))
            context.addLine(to: CGPoint(x: 2700, y: 3500))
            context.strokePath()
        }

        guard let data = rendered.jpegData(compressionQuality: 0.86),
              let jpeg = UIImage(data: data) else {
            XCTFail("Unable to create high-resolution JPEG fixture")
            return rendered
        }
        return jpeg
    }

    private func makeSyntheticPage() -> UIImage {
        let size = CGSize(width: 1200, height: 1600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            let colors = [
                UIColor(white: 0.99, alpha: 1).cgColor,
                UIColor(white: 0.89, alpha: 1).cgColor,
                UIColor(white: 1.00, alpha: 1).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0, 0.42, 1]
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: locations
            )!
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: size.width, y: size.height),
                options: []
            )

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 10
            let textAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .regular),
                .foregroundColor: UIColor(white: 0.08, alpha: 1),
                .paragraphStyle: paragraph
            ]
            let body = String(
                repeating: "LXTsoft 扫描文档 Smart HD 2026\n简体中文与 English OCR 测试\n",
                count: 18
            )
            (body as NSString).draw(
                in: CGRect(x: 70, y: 80, width: 1060, height: 1400),
                withAttributes: textAttributes
            )

            UIColor(red: 0.78, green: 0.12, blue: 0.14, alpha: 1).setStroke()
            context.setLineWidth(12)
            context.move(to: CGPoint(x: 100, y: 1180))
            context.addLine(to: CGPoint(x: 1080, y: 1240))
            context.strokePath()
        }
    }
}

private struct ImageMetrics {
    let width: Int
    let height: Int
    let mean: Double
    let standardDeviation: Double
    let p05: Double
    let p50: Double
    let p95: Double
    let darkRatio: Double
    let darkRatio180: Double
    let nearWhiteRatio: Double
    let paperChroma: Double
    let paperYellowBias: Double
    let edgeEnergy: Double
    let tileMeanStandardDeviation: Double
    let tileMeanRange: Double
    let redInkRatio: Double
    let saturatedRatio: Double

    init(image: UIImage) throws {
        guard let cgImage = image.cgImage else {
            throw NSError(domain: "SmartHDTests.metrics", code: 1)
        }

        let sourceWidth = cgImage.width
        let sourceHeight = cgImage.height
        let scale = min(1.0, 800.0 / Double(max(sourceWidth, sourceHeight)))
        width = max(1, Int(Double(sourceWidth) * scale))
        height = max(1, Int(Double(sourceHeight) * scale))

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let bitmap = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "SmartHDTests.metrics", code: 2)
        }
        bitmap.interpolationQuality = .medium
        bitmap.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var luminance = [Double](repeating: 0, count: width * height)
        var sum = 0.0
        var squareSum = 0.0
        var darkCount = 0
        var dark180Count = 0
        var nearWhiteCount = 0
        var saturatedCount = 0
        var redInkCount = 0
        var paperChromaSum = 0.0
        var paperYellowBiasSum = 0.0
        var paperSampleCount = 0

        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let red = Double(pixels[offset])
                let green = Double(pixels[offset + 1])
                let blue = Double(pixels[offset + 2])
                let value = 0.2126 * red + 0.7152 * green + 0.0722 * blue
                let index = y * width + x
                luminance[index] = value
                sum += value
                squareSum += value * value

                if value < 100 { darkCount += 1 }
                if value < 180 { dark180Count += 1 }
                if value >= 245 { nearWhiteCount += 1 }

                let high = max(red, green, blue)
                let low = min(red, green, blue)
                let chroma = high - low
                if chroma > 24 && high > 60 { saturatedCount += 1 }
                if red - green > 18 && red - blue > 18 && red > 85 {
                    redInkCount += 1
                }
                if value > 180 && chroma < 70 {
                    paperChromaSum += chroma
                    paperYellowBiasSum += max(0, red - blue)
                    paperSampleCount += 1
                }
            }
        }

        var edgeTotal = 0.0
        var edgeCount = 0
        if width > 1 && height > 1 {
            for y in 1..<height {
                for x in 1..<width {
                    let center = luminance[y * width + x]
                    edgeTotal += abs(center - luminance[y * width + x - 1])
                    edgeTotal += abs(center - luminance[(y - 1) * width + x])
                    edgeCount += 2
                }
            }
        }

        var tileMeans = [Double]()
        for y in stride(from: 0, to: height, by: 64) {
            for x in stride(from: 0, to: width, by: 64) {
                let maxY = min(y + 64, height)
                let maxX = min(x + 64, width)
                var tileTotal = 0.0
                var tileCount = 0
                for ty in y..<maxY {
                    for tx in x..<maxX {
                        tileTotal += luminance[ty * width + tx]
                        tileCount += 1
                    }
                }
                if tileCount > 0 && tileTotal / Double(tileCount) > 120 {
                    tileMeans.append(tileTotal / Double(tileCount))
                }
            }
        }

        let count = width * height
        mean = sum / Double(count)
        let variance = max(0, squareSum / Double(count) - mean * mean)
        standardDeviation = sqrt(variance)
        darkRatio = Double(darkCount) / Double(count)
        darkRatio180 = Double(dark180Count) / Double(count)
        nearWhiteRatio = Double(nearWhiteCount) / Double(count)
        saturatedRatio = Double(saturatedCount) / Double(count)
        redInkRatio = Double(redInkCount) / Double(count)
        paperChroma = paperSampleCount > 0 ? paperChromaSum / Double(paperSampleCount) : 0
        paperYellowBias = paperSampleCount > 0 ? paperYellowBiasSum / Double(paperSampleCount) : 0
        edgeEnergy = edgeCount > 0 ? edgeTotal / Double(edgeCount) : 0

        let sorted = luminance.sorted()
        p05 = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.05))]
        p50 = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.50))]
        p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * 0.95))]

        if tileMeans.isEmpty {
            tileMeanStandardDeviation = 0
            tileMeanRange = 0
        } else {
            let tileMean = tileMeans.reduce(0, +) / Double(tileMeans.count)
            let tileVariance = tileMeans.reduce(0) { $0 + ($1 - tileMean) * ($1 - tileMean) } / Double(tileMeans.count)
            tileMeanStandardDeviation = sqrt(max(0, tileVariance))
            tileMeanRange = (tileMeans.max() ?? 0) - (tileMeans.min() ?? 0)
        }
    }

    func referenceScore(against target: ImageMetrics, profile: String) -> Double {
        let isWarm = profile == "warmColor"
        let brightnessFloor = isWarm ? 12.0 : 11.0
        let medianFloor = isWarm ? 18.0 : 10.0
        let chromaFloor = isWarm ? 8.0 : 4.0
        let yellowFloor = isWarm ? 8.0 : 3.0

        var score = 0.0
        score += abs(mean - target.mean) / brightnessFloor
        score += abs(p50 - target.p50) / medianFloor
        score += abs(p05 - target.p05) / 45.0
        score += max(0, target.standardDeviation * 0.58 - standardDeviation) / max(18.0, target.standardDeviation * 0.30)
        score += max(0, target.darkRatio180 * 0.52 - darkRatio180) / max(0.008, target.darkRatio180 * 0.52)
        score += abs(paperChroma - target.paperChroma) / chromaFloor
        score += abs(paperYellowBias - target.paperYellowBias) / yellowFloor
        score += max(0, target.edgeEnergy * 0.55 - edgeEnergy) / max(0.5, target.edgeEnergy * 0.55)
        if target.redInkRatio > 0.002 {
            score += max(0, target.redInkRatio * 0.58 - redInkRatio) / (target.redInkRatio * 0.58)
        }
        if isWarm {
            score += max(0, nearWhiteRatio - max(target.nearWhiteRatio + 0.08, 0.075)) / 0.05
        } else {
            score += max(0, target.nearWhiteRatio * 0.80 - nearWhiteRatio) / 0.12
        }
        return score
    }
}

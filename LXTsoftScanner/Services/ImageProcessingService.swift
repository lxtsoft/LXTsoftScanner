import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum ImageProcessingService {
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .useSoftwareRenderer: false,
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            .cacheIntermediates: true
        ]
        return CIContext(options: options)
    }()

    // Divides the source by a low-frequency paper/illumination estimate. The
    // estimate is made from a reduced image so camera noise and letter strokes
    // do not become part of the paper map. Unlike a hard threshold, this keeps
    // gray handwriting, small print, red annotations and colored highlights.
    private static let normalizeKernel = CIColorKernel(source: """
        kernel vec4 lxtNormalizeDocument(__sample sourcePixel, __sample paperPixel) {
            vec3 source = clamp(sourcePixel.rgb, 0.0, 1.0);
            vec3 paper = max(paperPixel.rgb, vec3(0.18, 0.18, 0.18));
            vec3 ratio = source / paper;

            float luminance = dot(ratio, vec3(0.2126, 0.7152, 0.0722));
            float mapped = clamp((luminance - 0.006) / 0.974, 0.0, 1.0);
            mapped = pow(mapped, 0.96);

            float chromaScale = mapped / max(luminance, 0.001);
            vec3 color = ratio * chromaScale;
            color = mix(vec3(mapped, mapped, mapped), color, 0.90);

            return vec4(clamp(color, vec3(0.0, 0.0, 0.0), vec3(1.0, 1.0, 1.0)), sourcePixel.a);
        }
        """)

    static func normalized(_ image: UIImage) -> UIImage {
        let targetSize = image.size
        guard targetSize.width > 0, targetSize.height > 0 else { return image }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { context in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: targetSize))
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    static func render(
        page: ScanPage,
        original: UIImage,
        maxDimension: CGFloat = 2400,
        includeAnnotations: Bool = true,
        watermark: WatermarkConfiguration? = nil
    ) -> UIImage {
        let base = normalized(original)
        guard let source = CIImage(image: base) else { return base }

        var output = source
        if page.cropQuad != .full {
            output = perspectiveCorrected(output, quad: page.cropQuad)
        }
        output = rotate(output, quarterTurns: page.rotationQuarterTurns)

        // Work at the requested output resolution before enhancement. This
        // keeps thumbnails fast and makes edge-enhancement radii predictable.
        output = resize(output, maxDimension: maxDimension)
        output = applyFilter(page.filter, to: output)

        guard let cgImage = context.createCGImage(output, from: output.extent) else {
            return base
        }
        var result = UIImage(cgImage: cgImage, scale: 1, orientation: .up)

        if includeAnnotations && !page.annotations.isEmpty {
            result = drawAnnotations(page.annotations, on: result)
        }
        if let watermark, watermark.enabled, !watermark.text.isEmpty {
            result = drawWatermark(watermark, on: result)
        }
        return result
    }

    static func render(filter: ScanFilter, original: UIImage, maxDimension: CGFloat = 2400) -> UIImage {
        let page = ScanPage(imageFileName: "preview", filter: filter)
        return render(page: page, original: original, maxDimension: maxDimension)
    }

    static func makeThumbnail(original: UIImage, maxDimension: CGFloat = 720) -> UIImage {
        let page = ScanPage(imageFileName: "thumbnail", filter: .smartHD)
        return render(page: page, original: original, maxDimension: maxDimension, includeAnnotations: false)
    }

    private static func perspectiveCorrected(_ image: CIImage, quad sourceQuad: CropQuad) -> CIImage {
        let quad = sourceQuad.clamped()
        let extent = image.extent
        let width = extent.width
        let height = extent.height

        func point(_ normalized: CGPoint) -> CGPoint {
            CGPoint(
                x: extent.minX + normalized.x * width,
                y: extent.minY + (1 - normalized.y) * height
            )
        }

        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = image
        filter.topLeft = point(quad.topLeft)
        filter.topRight = point(quad.topRight)
        filter.bottomLeft = point(quad.bottomLeft)
        filter.bottomRight = point(quad.bottomRight)
        guard let output = filter.outputImage else { return image }
        return translatedToOrigin(output)
    }

    private static func rotate(_ image: CIImage, quarterTurns: Int) -> CIImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else { return image }

        var output = translatedToOrigin(image)
        for _ in 0..<turns {
            let radians = -CGFloat.pi / 2
            let extent = output.extent
            let center = extent.center
            var transform = CGAffineTransform(translationX: center.x, y: center.y)
            transform = transform.rotated(by: radians)
            transform = transform.translatedBy(x: -center.x, y: -center.y)
            output = output.transformed(by: transform)
            output = translatedToOrigin(output)
        }
        return output
    }

    private static func applyFilter(_ filter: ScanFilter, to input: CIImage) -> CIImage {
        switch filter {
        case .original:
            return clamped(input)

        case .smartHD:
            return smartHD(input)

        case .color:
            var output = input.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.24])
            output = output.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.08])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.10,
                kCIInputContrastKey: 1.07,
                kCIInputBrightnessKey: 0.008
            ])
            output = sharpen(output, extent: input.extent, intensity: 0.52)
            return clamped(output)

        case .lighten:
            var output = input.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": 0.82,
                "inputHighlightAmount": 0.96
            ])
            output = output.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.16])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.92,
                kCIInputContrastKey: 1.12,
                kCIInputBrightnessKey: 0.035
            ])
            output = sharpen(output, extent: input.extent, intensity: 0.62)
            return clamped(output)

        case .grayscale:
            var output = normalizeDocument(input)
            output = output.applyingFilter("CIPhotoEffectMono")
            output = output.applyingFilter("CIToneCurve", parameters: toneCurveParameters)
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.08
            ])
            output = sharpen(output, extent: input.extent, intensity: 0.68)
            return clamped(output)

        case .blackAndWhite:
            var output = normalizeDocument(input)
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.0
            ])
            output = output.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0.00, y: 0.00),
                "inputPoint1": CIVector(x: 0.12, y: 0.005),
                "inputPoint2": CIVector(x: 0.48, y: 0.42),
                "inputPoint3": CIVector(x: 0.82, y: 0.97),
                "inputPoint4": CIVector(x: 1.00, y: 1.00)
            ])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.10
            ])
            output = sharpen(output, extent: input.extent, intensity: 0.76)
            return clamped(output)

        case .ink:
            var output = normalizeDocument(input)
            output = output.applyingFilter("CIPhotoEffectMono")
            output = output.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0.00, y: 0.01),
                "inputPoint1": CIVector(x: 0.13, y: 0.01),
                "inputPoint2": CIVector(x: 0.46, y: 0.45),
                "inputPoint3": CIVector(x: 0.80, y: 0.96),
                "inputPoint4": CIVector(x: 1.00, y: 1.00)
            ])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.16,
                kCIInputBrightnessKey: 0.005
            ])
            output = sharpen(output, extent: input.extent, intensity: 0.80)
            return clamped(output)
        }
    }

    private static func smartHD(_ input: CIImage) -> CIImage {
        var output = normalizeDocument(input)
        output = output.applyingFilter("CIToneCurve", parameters: toneCurveParameters)
        output = output.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.20])
        output = output.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1.08,
            kCIInputContrastKey: 1.03,
            kCIInputBrightnessKey: 0.0
        ])
        output = output.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.022,
            "inputSharpness": 0.24
        ])
        output = sharpen(output, extent: input.extent, intensity: 0.80)
        return clamped(output)
    }

    private static var toneCurveParameters: [String: Any] {
        [
            "inputPoint0": CIVector(x: 0.00, y: 0.00),
            "inputPoint1": CIVector(x: 0.10, y: 0.025),
            "inputPoint2": CIVector(x: 0.48, y: 0.54),
            "inputPoint3": CIVector(x: 0.82, y: 0.985),
            "inputPoint4": CIVector(x: 1.00, y: 1.00)
        ]
    }

    private static func sharpen(_ input: CIImage, extent: CGRect, intensity: CGFloat) -> CIImage {
        let longest = max(extent.width, extent.height)
        let scale = max(0.85, min(2.2, longest / 1900.0))
        return input.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 1.15 * scale,
            kCIInputIntensityKey: intensity
        ])
    }

    private static func normalizeDocument(_ input: CIImage) -> CIImage {
        guard let normalizeKernel else { return documentEnhancerFallback(input) }

        let extent = translatedToOrigin(input).extent
        let illumination = makeIlluminationMap(input)
        guard let normalized = normalizeKernel.apply(
            extent: extent,
            arguments: [input, illumination]
        ) else {
            return documentEnhancerFallback(input)
        }
        return normalized.cropped(to: extent)
    }

    private static func makeIlluminationMap(_ input: CIImage) -> CIImage {
        let extent = translatedToOrigin(input).extent
        let longest = max(extent.width, extent.height)
        guard longest > 0 else { return input }

        let analysisScale = min(1.0, 900.0 / longest)
        let small = translatedToOrigin(
            input.transformed(by: CGAffineTransform(scaleX: analysisScale, y: analysisScale))
        )
        let blurRadius = max(8.0, min(small.extent.width, small.extent.height) * 0.028)
        let blurred = small
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            .cropped(to: small.extent)
        let upscale = max(1.0, 1.0 / analysisScale)
        let enlarged = blurred.transformed(
            by: CGAffineTransform(scaleX: upscale, y: upscale)
        )
        return translatedToOrigin(enlarged).cropped(to: extent)
    }

    private static func documentEnhancerFallback(_ input: CIImage) -> CIImage {
        var output = input.applyingFilter("CIDocumentEnhancer", parameters: [
            kCIInputAmountKey: 0.72
        ])
        output = output.applyingFilter("CIHighlightShadowAdjust", parameters: [
            "inputShadowAmount": 0.42,
            "inputHighlightAmount": 0.96
        ])
        output = output.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1.06,
            kCIInputContrastKey: 1.08,
            kCIInputBrightnessKey: 0.01
        ])
        return sharpen(output, extent: input.extent, intensity: 0.72)
    }

    private static func resize(_ image: CIImage, maxDimension: CGFloat) -> CIImage {
        let extent = image.extent
        let longest = max(extent.width, extent.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        return translatedToOrigin(image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
    }

    private static func clamped(_ image: CIImage) -> CIImage {
        image.applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ])
    }

    private static func translatedToOrigin(_ image: CIImage) -> CIImage {
        let extent = image.extent
        guard extent.origin != .zero else { return image }
        return image.transformed(
            by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y)
        )
    }

    private static func drawAnnotations(_ annotations: [InkStroke], on image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
            for stroke in annotations where stroke.points.count > 1 {
                let path = UIBezierPath()
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.lineWidth = max(1, stroke.width * image.size.width / 1000)
                for (index, point) in stroke.points.enumerated() {
                    let target = CGPoint(x: point.x * image.size.width, y: point.y * image.size.height)
                    if index == 0 {
                        path.move(to: target)
                    } else {
                        path.addLine(to: target)
                    }
                }
                (UIColor(hex: stroke.colorHex) ?? .systemRed).setStroke()
                path.stroke()
            }
        }
    }

    static func drawWatermark(_ watermark: WatermarkConfiguration, on image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: image.size, format: format).image { rendererContext in
            image.draw(in: CGRect(origin: .zero, size: image.size))
            let context = rendererContext.cgContext
            let fontSize = max(22, image.size.width * 0.035)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: UIColor.black.withAlphaComponent(watermark.opacity)
            ]
            let text = watermark.text as NSString
            let textSize = text.size(withAttributes: attributes)
            let stepX = max(textSize.width + 90, 180)
            let stepY = max(textSize.height + 120, 150)

            context.saveGState()
            context.translateBy(x: image.size.width / 2, y: image.size.height / 2)
            context.rotate(by: CGFloat(watermark.angle * .pi / 180))
            context.translateBy(x: -image.size.width / 2, y: -image.size.height / 2)

            if watermark.tiled {
                var y = -image.size.height
                while y < image.size.height * 2 {
                    var x = -image.size.width
                    while x < image.size.width * 2 {
                        text.draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
                        x += stepX
                    }
                    y += stepY
                }
            } else {
                text.draw(
                    at: CGPoint(
                        x: (image.size.width - textSize.width) / 2,
                        y: (image.size.height - textSize.height) / 2
                    ),
                    withAttributes: attributes
                )
            }
            context.restoreGState()
        }
    }
}

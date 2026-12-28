import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum ImageProcessingService {
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [
            .useSoftwareRenderer: false,
            .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any
        ]
        return CIContext(options: options)
    }()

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
        output = applyFilter(page.filter, to: output)
        output = resize(output, maxDimension: maxDimension)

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
        var output = input

        switch filter {
        case .original:
            return output

        case .smartHD:
            output = smartHD(output)

        case .color:
            output = output.applyingFilter("CIExposureAdjust", parameters: [
                kCIInputEVKey: 0.08
            ])
            output = output.applyingFilter("CIVibrance", parameters: [
                "inputAmount": 0.18
            ])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.04,
                kCIInputContrastKey: 1.06,
                kCIInputBrightnessKey: 0.01
            ])

        case .lighten:
            output = output.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": 0.84,
                "inputHighlightAmount": 1.0
            ])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0.82,
                kCIInputContrastKey: 1.09,
                kCIInputBrightnessKey: 0.055
            ])

        case .grayscale:
            output = output.applyingFilter("CIPhotoEffectMono")
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.16,
                kCIInputBrightnessKey: 0.02
            ])

        case .blackAndWhite:
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 0,
                kCIInputContrastKey: 1.0,
                kCIInputBrightnessKey: 0.02
            ])
            output = output.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0.00, y: 0.00),
                "inputPoint1": CIVector(x: 0.18, y: 0.07),
                "inputPoint2": CIVector(x: 0.55, y: 0.70),
                "inputPoint3": CIVector(x: 0.84, y: 0.96),
                "inputPoint4": CIVector(x: 1.00, y: 1.00)
            ])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.18
            ])

        case .ink:
            output = output.applyingFilter("CIPhotoEffectMono")
            output = output.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0.00, y: 0.02),
                "inputPoint1": CIVector(x: 0.16, y: 0.03),
                "inputPoint2": CIVector(x: 0.48, y: 0.64),
                "inputPoint3": CIVector(x: 0.78, y: 0.95),
                "inputPoint4": CIVector(x: 1.00, y: 1.00)
            ])
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1.24,
                kCIInputBrightnessKey: 0.03
            ])
        }

        return clamped(output)
    }

    private static func smartHD(_ input: CIImage) -> CIImage {
        let extent = input.extent
        let longest = max(extent.width, extent.height)
        let blurRadius = min(max(longest * 0.022, 18), 96)

        let illumination = input
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: blurRadius])
            .cropped(to: extent)

        // Normalize page brightness against the estimated illumination field.
        // CIDivideBlendMode treats the background image as the numerator, so the
        // original scan must be the background and the blurred field the source.
        // Reversing them clips dark strokes to white and produces a blank page.
        var output = illumination.applyingFilter("CIDivideBlendMode", parameters: [
            kCIInputBackgroundImageKey: input
        ])
        output = clamped(output)

        output = output.applyingFilter("CIToneCurve", parameters: [
            "inputPoint0": CIVector(x: 0.00, y: 0.00),
            "inputPoint1": CIVector(x: 0.10, y: 0.015),
            "inputPoint2": CIVector(x: 0.55, y: 0.72),
            "inputPoint3": CIVector(x: 0.91, y: 0.99),
            "inputPoint4": CIVector(x: 1.00, y: 1.00)
        ])
        output = output.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 0.88,
            kCIInputContrastKey: 1.16,
            kCIInputBrightnessKey: 0.028
        ])
        output = output.applyingFilter("CIHighlightShadowAdjust", parameters: [
            "inputShadowAmount": 0.92,
            "inputHighlightAmount": 0.98
        ])
        output = output.applyingFilter("CIVibrance", parameters: [
            "inputAmount": 0.12
        ])
        output = output.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.18,
            "inputSharpness": 0.46
        ])
        output = output.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 1.3,
            kCIInputIntensityKey: 0.52
        ])
        return clamped(output)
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


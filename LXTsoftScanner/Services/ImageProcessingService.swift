import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

enum SmartHDProfile {
    case warmColor
    case whiteBackground
}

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

    // Neutralizes uneven paper illumination while preserving thin gray rules,
    // colored ink and a slight warm-paper tone. The local paper map is a
    // smoothed maximum so dense text does not incorrectly become the paper.
    private static let normalizeKernel = CIColorKernel(source: """
        kernel vec4 lxtNormalizeDocument(__sample sourcePixel, __sample paperPixel) {
            vec3 source = clamp(sourcePixel.rgb, 0.0, 1.0);
            vec3 paper = max(paperPixel.rgb, vec3(0.14, 0.14, 0.14));

            // Strip the paper color and uneven illumination by mapping the local
            // paper sample to a neutral near-white target. Ink keeps its density
            // because the same local correction is applied to every channel.
            vec3 paperTarget = vec3(0.992, 0.990, 0.984);
            vec3 color = clamp(
                source / paper * paperTarget,
                vec3(0.0, 0.0, 0.0),
                vec3(1.12, 1.12, 1.12)
            );

            float luminance = dot(color, vec3(0.2126, 0.7152, 0.0722));
            float high = max(color.r, max(color.g, color.b));
            float low = min(color.r, min(color.g, color.b));
            float chroma = high - low;

            // Preserve coloured pen strokes. High-luminance paper-stain
            // neutralization must not match bright red ink: the old mask
            // removed up to 52% of its colour and made annotations disappear.
            color = vec3(luminance, luminance, luminance)
                + (color - vec3(luminance, luminance, luminance)) * 1.16;
            float faintPaperStain = smoothstep(0.018, 0.075, chroma)
                * (1.0 - smoothstep(0.12, 0.24, chroma))
                * smoothstep(0.84, 0.98, luminance);
            color = mix(color, vec3(luminance), faintPaperStain * 0.28);

            // Match the clean scanning style of the reference: only bright,
            // nearly-neutral paper is clipped to white. Gray rules, pencil and
            // small print remain below this mask and therefore survive.
            float neutralPaper = (1.0 - smoothstep(0.012, 0.085, chroma))
                * smoothstep(0.76, 0.95, luminance);
            color = mix(color, vec3(1.0), neutralPaper * 0.92);

            return vec4(clamp(color, vec3(0.0, 0.0, 0.0), vec3(1.0, 1.0, 1.0)), sourcePixel.a);
        }
        """)

    // Warm colour scans must keep the physical paper tint. This kernel removes
    // illumination falloff only; it deliberately does not clip bright paper to
    // white or neutralize per-channel paper colour. Targets are taken from the
    // reference App's warm-colour exports (cream paper, dark pencil, colour ink).
    private static let warmNormalizeKernel = CIColorKernel(source: """
        kernel vec4 lxtNormalizeWarmDocument(__sample sourcePixel, __sample paperPixel) {
            vec3 source = clamp(sourcePixel.rgb, 0.0, 1.0);
            vec3 paper = max(paperPixel.rgb, vec3(0.14, 0.14, 0.14));

            // Local division removes the paper colour cast, but the reference
            // warm export deliberately retains the page's broad illumination
            // falloff. Fully flattening the paper pushed every shadowed area to
            // the same cream level and removed the reference's mid-tone density.
            // Keep a measured amount of the absolute paper level as a slow
            // shading factor; local paper samples are unaffected by nearby text.
            vec3 ratio = clamp(source / paper, vec3(0.0), vec3(1.08));
            float paperLevel = dot(paper, vec3(0.2126, 0.7152, 0.0722));
            float lit = smoothstep(0.60, 0.90, paperLevel);
            float pageShade = mix(0.82, 1.0, lit);
            vec3 color = pow(ratio, vec3(0.96)) * vec3(0.900, 0.889, 0.846);
            color *= pageShade;
            vec3 shoulder = vec3(0.88) + (color - vec3(0.88)) * 0.55;
            color = mix(color, shoulder, step(vec3(0.88), color));

            // Recover a little colour separation without inventing a yellow cast
            // in neutral black strokes.
            float luminance = dot(color, vec3(0.2126, 0.7152, 0.0722));
            color = vec3(luminance) + (color - vec3(luminance)) * 1.04;

            return vec4(clamp(color, vec3(0.0), vec3(1.0)), sourcePixel.a);
        }
        """)

    // Final warm-output calibration fitted against the reference App's exported
    // warm samples. It is intentionally applied after resize and sharpening:
    // the reference curve describes the finished scan, not the intermediate
    // illumination-corrected image. The narrow highlight band restores paper
    // brightness without lifting dark pencil strokes; the low-luminance chroma
    // mask preserves red/blue annotations instead of globally oversaturating.
    private static let warmOutputCalibrationKernel = CIColorKernel(source: """
        kernel vec4 lxtCalibrateWarmOutput(__sample pixel) {
            vec3 color = clamp(pixel.rgb, 0.0, 1.0);
            float sourceLuma = dot(color, vec3(0.2126, 0.7152, 0.0722));

            float curveBump = exp(-pow((sourceLuma - 0.828) / 0.22, 2.0));
            float toe = clamp(sourceLuma / 0.11, 0.0, 1.0);
            float toeMask = toe * toe * (3.0 - 2.0 * toe);
            float paperIn = smoothstep(0.78, 0.82, sourceLuma);
            float paperOut = smoothstep(0.83, 0.85, sourceLuma);

            float midInk = smoothstep(0.42, 0.74, sourceLuma)
                * (1.0 - smoothstep(0.84, 0.92, sourceLuma));
            float calibratedLuma = sourceLuma
                + 0.70 * (sourceLuma - 0.828) * curveBump
                + 0.056 * (1.0 - toeMask)
                - 0.005
                + 0.015 * paperIn * (1.0 - paperOut)
                + 0.010 * smoothstep(0.78, 0.82, sourceLuma)
                    * (1.0 - smoothstep(0.87, 0.93, sourceLuma))
                - 0.008 * sourceLuma * midInk;
            calibratedLuma = clamp(calibratedLuma, 0.0, 1.0);
            color = clamp(color + (calibratedLuma - sourceLuma), 0.0, 1.0);

            float luma = dot(color, vec3(0.2126, 0.7152, 0.0722));
            float chroma = max(color.r, max(color.g, color.b))
                - min(color.r, min(color.g, color.b));
            float colorMask = smoothstep(0.04, 0.29, chroma)
                * (1.0 - smoothstep(0.74, 0.94, luma));
            // Bright paper keeps a cream tint but must not drift into a strong
            // yellow cast or leave chroma on the outer frame. Dark pen strokes
            // fall outside paperMask, so their ink colour stays fully saturated.
            float paperMask = smoothstep(0.72, 0.88, luma);
            color = vec3(luma) + (color - vec3(luma))
                * (1.0 + 1.6 * colorMask)
                * (1.0 - 0.30 * paperMask);

            return vec4(clamp(color, vec3(0.0), vec3(1.0)), pixel.a);
        }
        """)

    // Final white-background calibration fitted against the reference App's
    // finished exports. It restores mid-tone density for table rules and small
    // print while leaving paper at white and keeping chroma on annotations.
    private static let whiteOutputCalibrationKernel = CIColorKernel(source: """
        kernel vec4 lxtCalibrateWhiteOutput(__sample pixel) {
            vec3 color = clamp(pixel.rgb, 0.0, 1.0);
            float sourceLuma = dot(color, vec3(0.2126, 0.7152, 0.0722));

            // The shoulder protects bright paper exactly at white. The middle
            // section deepens faint print and hairlines flattened by
            // illumination normalization without altering true black ink.
            float calibratedLuma = sourceLuma
                - 0.44 * sourceLuma
                    * smoothstep(0.22, 0.60, sourceLuma)
                    * (1.0 - smoothstep(0.970, 0.999, sourceLuma));
            float chromaForDensity = max(color.r, max(color.g, color.b))
                - min(color.r, min(color.g, color.b));
            float neutralMidtone = 1.0 - smoothstep(0.035, 0.16, chromaForDensity);
            float extraMidtoneDensity = 0.13 * sourceLuma
                * smoothstep(0.22, 0.60, sourceLuma)
                * (1.0 - smoothstep(0.94, 0.995, sourceLuma))
                * neutralMidtone;
            calibratedLuma = clamp(calibratedLuma - extraMidtoneDensity, 0.0, 1.0);

            float colorMask = smoothstep(0.025, 0.18, sourceLuma)
                * (1.0 - smoothstep(0.70, 0.92, sourceLuma));
            color = vec3(calibratedLuma)
                + (color - vec3(sourceLuma)) * (1.0 + 1.5 * colorMask);

            // Keep red pen strokes legible without amplifying them into
            // neon magenta: a mild selective correction preserves ink hue
            // while matching the reference App's low-chroma white output.
            float redDominance = color.r - max(color.g, color.b);
            float neutralSecondary = 1.0
                - smoothstep(0.010, 0.090, abs(color.g - color.b));
            float colorLuma = dot(color, vec3(0.2126, 0.7152, 0.0722));
            float redInkMask = smoothstep(0.003, 0.055, redDominance)
                * neutralSecondary
                * smoothstep(0.080, 0.300, colorLuma)
                * (1.0 - smoothstep(0.94, 0.995, max(color.r, max(color.g, color.b))));
            color.r = clamp(color.r + 0.16 * redInkMask, 0.0, 1.0);
            color.g = clamp(color.g - 0.10 * redInkMask, 0.0, 1.0);
            color.b = clamp(color.b - 0.10 * redInkMask, 0.0, 1.0);
            return vec4(clamp(color, vec3(0.0), vec3(1.0)), pixel.a);
        }
        """)

    // A separate, small-radius pass restores faint print and hairlines that
    // were already soft in the camera JPEG. Restricting the difference to
    // mid-tone weak edges avoids extra halos on strong black rules.
    private static let whiteWeakDetailKernel = CIColorKernel(source: """
        kernel vec4 lxtRecoverWhiteWeakDetail(__sample sourcePixel, __sample blurPixel) {
            vec3 source = clamp(sourcePixel.rgb, 0.0, 1.0);
            vec3 blurred = clamp(blurPixel.rgb, 0.0, 1.0);
            float sourceLuma = dot(source, vec3(0.2126, 0.7152, 0.0722));
            float blurLuma = dot(blurred, vec3(0.2126, 0.7152, 0.0722));
            float detail = sourceLuma - blurLuma;
            float low = min(sourceLuma, blurLuma);
            float high = max(sourceLuma, blurLuma);
            float inkRange = smoothstep(0.075, 0.28, low)
                * (1.0 - smoothstep(0.94, 0.995, high));
            float weakDetail = 1.0 - smoothstep(0.045, 0.19, abs(detail));
            float recovery = detail * 0.80 * inkRange * weakDetail;
            return vec4(clamp(source + vec3(recovery), vec3(0.0), vec3(1.0)), sourcePixel.a);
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
        smartHDProfile: SmartHDProfile = .whiteBackground,
        includeAnnotations: Bool = true,
        watermark: WatermarkConfiguration? = nil
    ) -> UIImage {
        let base = normalized(original)
        guard let source = CIImage(image: base) else { return base }

        var output = source
        if page.cropQuad != .full {
            output = perspectiveCorrected(output, quad: page.cropQuad)
        }
        if page.flipVertical {
            output = flipVertically(output)
        }
        output = rotate(output, quarterTurns: page.rotationQuarterTurns)

        // Smart HD first neutralizes illumination at native crop resolution,
        // then performs a Lanczos-style enlargement and detail sharpening. This
        // preserves fine table rules better than enlarging a mostly-white image.
        // Smart HD (white background) and Color (warm paper preserving) share
        // the same illumination normalization, Lanczos enlargement and detail
        // sharpening. Color uses the warm profile so handwriting and red/blue
        // annotations keep the original paper tone instead of being bleached.
        if page.filter == .smartHD || page.filter == .color {
            let profile: SmartHDProfile = page.filter == .color ? .warmColor : smartHDProfile
            output = smartHDBase(output, profile: profile)
            output = resize(
                output,
                maxDimension: maxDimension,
                allowUpscale: maxDimension >= 1800,
                useLanczos: true
            )
            output = smartHDSharpen(output)
            switch profile {
            case .warmColor:
                output = calibrateWarmOutput(output)
            case .whiteBackground:
                output = recoverWhiteWeakDetail(output)
                output = calibrateWhiteOutput(output)
            }
        } else {
            // Other filters retain the fast preview-first pipeline.
            output = resize(output, maxDimension: maxDimension)
            output = applyFilter(page.filter, to: output)
        }

        guard let cgImage = context.createCGImage(output, from: output.extent) else {
            return base
        }
        var result = UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        let whitePaper = page.filter == .smartHD && smartHDProfile == .whiteBackground
            || page.filter == .grayscale
            || page.filter == .blackAndWhite
            || page.filter == .ink
        result = repairBorder(result, whitePaper: whitePaper)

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

    // A 1 px transparent/dark seam can appear at the right/bottom edge after
    // CI sampling and is amplified by Lanczos resize and unsharp masking.
    // Rebuild a narrow outer frame from clean inner pixels so the final JPEG
    // has no dark or coloured fringe on any of the four edges.
    private static func repairBorder(_ image: UIImage, whitePaper: Bool) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width
        let height = cg.height
        let margin = whitePaper ? 8 : 12
        // Warm-paper exports cannot be filled with pure white. A reconstruction
        // seam or a narrow dark background strip near the border would otherwise
        // be stretched across the outer frame, so sample a slightly deeper clean
        // paper band for the outer frame while keeping the inner image intact.
        let cleanInset = whitePaper ? margin : margin + 6
        guard width > cleanInset * 4, height > cleanInset * 4,
              let inner = cg.cropping(to: CGRect(
                  x: margin,
                  y: margin,
                  width: width - 2 * margin,
                  height: height - 2 * margin
              )),
              let clean = cg.cropping(to: CGRect(
                  x: cleanInset,
                  y: cleanInset,
                  width: width - 2 * cleanInset,
                  height: height - 2 * cleanInset
              )) else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            if whitePaper {
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            } else {
                ctx.draw(clean, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            ctx.draw(inner, in: CGRect(
                x: margin,
                y: margin,
                width: width - 2 * margin,
                height: height - 2 * margin
            ))
        }
    }

    private static func perspectiveCorrected(_ image: CIImage, quad sourceQuad: CropQuad) -> CIImage {
        let quad = sourceQuad.clamped()
        let extent = image.extent
        let width = extent.width
        let height = extent.height

        // VNDocumentCamera and Vision rectangle detection on rectified pages
        // produce axis-aligned quads. CIPerspectiveCorrection adds a dark
        // reconstruction band along the left/bottom edges even for these
        // rectangular quads, so crop them directly with zero resampling.
        let axisAligned =
            abs(quad.topLeft.y - quad.topRight.y) <= 0.002 &&
            abs(quad.bottomLeft.y - quad.bottomRight.y) <= 0.002 &&
            abs(quad.topLeft.x - quad.bottomLeft.x) <= 0.002 &&
            abs(quad.topRight.x - quad.bottomRight.x) <= 0.002
        if axisAligned {
            let left = min(quad.topLeft.x, quad.bottomLeft.x) * width
            let right = max(quad.topRight.x, quad.bottomRight.x) * width
            let ciTop = (1 - min(quad.topLeft.y, quad.topRight.y)) * height
            let ciBottom = (1 - max(quad.bottomLeft.y, quad.bottomRight.y)) * height
            let rect = CGRect(
                x: extent.minX + left + 1,
                y: extent.minY + ciBottom + 1,
                width: max(1, right - left - 2),
                height: max(1, ciTop - ciBottom - 2)
            ).integral
            return translatedToOrigin(image.cropped(to: rect))
        }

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

    private static func flipVertically(_ image: CIImage) -> CIImage {
        let extent = translatedToOrigin(image).extent
        let center = extent.center
        var transform = CGAffineTransform(translationX: center.x, y: center.y)
        transform = transform.scaledBy(x: 1, y: -1)
        transform = transform.translatedBy(x: -center.x, y: -center.y)
        return translatedToOrigin(image.transformed(by: transform))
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
            return smartHDBase(input, profile: .whiteBackground)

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

    private static func smartHDBase(_ input: CIImage, profile: SmartHDProfile) -> CIImage {
        var output: CIImage
        switch profile {
        case .warmColor:
            output = normalizeWarmDocument(input)
            // Warm exports keep their paper base and therefore use only a small
            // contrast lift. The white-background tone curve would clip cream
            // paper to 255 and destroy the reference look.
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.01,
                kCIInputContrastKey: 1.025,
                kCIInputBrightnessKey: 0.0
            ])
        case .whiteBackground:
            output = normalizeDocument(input)
            output = output.applyingFilter("CIToneCurve", parameters: smartHDToneCurveParameters)
            output = output.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: 1.10,
                kCIInputContrastKey: 1.06,
                kCIInputBrightnessKey: 0.0
            ])
            output = output.applyingFilter("CIVibrance", parameters: ["inputAmount": 0.12])
        }
        output = output.applyingFilter("CINoiseReduction", parameters: [
            "inputNoiseLevel": 0.008,
            "inputSharpness": 0.10
        ])
        return clamped(output)
    }

    private static func smartHDSharpen(_ input: CIImage) -> CIImage {
        // Two scales recover small print and table hairlines without producing
        // the coarse halo caused by a single large unsharp radius. Radii track
        // the real output size so Smart HD retains the same edge scale when the
        // reference-sized 3200-3300 px export is produced.
        let extent = input.extent
        let longest = max(extent.width, extent.height)
        let detailScale = max(1.0, min(1.75, longest / 2400.0))
        let source = paddedForFilter(input)
        let fine = source.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 1.18 * detailScale,
            kCIInputIntensityKey: 0.96
        ])
        return fine.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 2.45 * detailScale,
            kCIInputIntensityKey: 0.14
        ]).cropped(to: extent)
    }

    private static var smartHDToneCurveParameters: [String: Any] {
        // Deepen ink and pencil strokes without pushing the paper background to
        // pure white. The steep middle section recovers faint gray fine print.
        [
            "inputPoint0": CIVector(x: 0.00, y: 0.00),
            "inputPoint1": CIVector(x: 0.16, y: 0.012),
            "inputPoint2": CIVector(x: 0.52, y: 0.38),
            "inputPoint3": CIVector(x: 0.86, y: 0.95),
            "inputPoint4": CIVector(x: 1.00, y: 1.00)
        ]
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
        return paddedForFilter(input).applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 1.15 * scale,
            kCIInputIntensityKey: intensity
        ]).cropped(to: extent)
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

    private static func calibrateWarmOutput(_ input: CIImage) -> CIImage {
        guard let warmOutputCalibrationKernel else { return input }
        let extent = translatedToOrigin(input).extent
        guard let calibrated = warmOutputCalibrationKernel.apply(
            extent: extent,
            arguments: [input]
        ) else {
            return input
        }
        return calibrated.cropped(to: extent)
    }

    private static func calibrateWhiteOutput(_ input: CIImage) -> CIImage {
        guard let whiteOutputCalibrationKernel else { return input }
        let extent = translatedToOrigin(input).extent
        guard let calibrated = whiteOutputCalibrationKernel.apply(
            extent: extent,
            arguments: [input]
        ) else {
            return input
        }
        return calibrated.cropped(to: extent)
    }

    private static func recoverWhiteWeakDetail(_ input: CIImage) -> CIImage {
        guard let whiteWeakDetailKernel else { return input }
        let source = translatedToOrigin(input)
        let extent = source.extent
        let longest = max(extent.width, extent.height)
        let radius = 1.20 * max(1.0, min(1.50, longest / 2400.0))
        let blurred = source
            .clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)
        guard let recovered = whiteWeakDetailKernel.apply(
            extent: extent,
            arguments: [source, blurred]
        ) else {
            return source
        }
        return recovered.cropped(to: extent)
    }

    private static func normalizeWarmDocument(_ input: CIImage) -> CIImage {
        guard let warmNormalizeKernel else { return documentEnhancerFallback(input) }
        let extent = translatedToOrigin(input).extent
        let illumination = makeIlluminationMap(input)
        guard let normalized = warmNormalizeKernel.apply(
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

        // Camera captures can retain a one-pixel dark/coloured seam after
        // perspective correction. If that seam reaches the illumination map,
        // morphology and the large blur make it bleed inward as a dark frame.
        // Exclude the outside 2.5% from the paper estimate, then extend the
        // clean inner estimate back across the full analysis extent. This only
        // changes the correction map; source pixels and edge handwriting remain.
        let insetRect = small.extent.insetBy(
            dx: small.extent.width * 0.025,
            dy: small.extent.height * 0.025
        )
        let inner = translatedToOrigin(small.cropped(to: insetRect))
        let stretched = inner
            .transformed(by: CGAffineTransform(
                scaleX: small.extent.width / max(1, inner.extent.width),
                y: small.extent.height / max(1, inner.extent.height)
            ))
            .cropped(to: small.extent)

        // A maximum morphology pass removes thin letters and table rules before
        // estimating paper brightness. Dense text must not darken its own local
        // paper estimate, otherwise normalization erases the very detail we need.
        let paperSource: CIImage
        if let maximum = CIFilter(name: "CIMorphologyMaximum") {
            maximum.setValue(stretched, forKey: kCIInputImageKey)
            maximum.setValue(6.0, forKey: kCIInputRadiusKey)
            paperSource = maximum.outputImage?.cropped(to: small.extent) ?? stretched
        } else {
            paperSource = stretched
        }
        let blurRatio: CGFloat = CIFilter(name: "CIMorphologyMaximum") == nil ? 0.065 : 0.045
        let blurRadius = max(8.0, max(small.extent.width, small.extent.height) * blurRatio)
        let blurred = paperSource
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

    private static func resize(
        _ image: CIImage,
        maxDimension: CGFloat,
        allowUpscale: Bool = false,
        useLanczos: Bool = false
    ) -> CIImage {
        let extent = image.extent
        let longest = max(extent.width, extent.height)
        guard longest > 0, maxDimension > 0 else { return image }
        guard longest > maxDimension || (allowUpscale && longest < maxDimension) else { return image }
        let scale = maxDimension / longest
        let target = CGRect(
            x: 0,
            y: 0,
            width: round(extent.width * scale),
            height: round(extent.height * scale)
        )
        let source = paddedForFilter(image)
        let scaled: CIImage
        if useLanczos {
            scaled = source.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: scale,
                kCIInputAspectRatioKey: 1.0
            ])
        } else {
            scaled = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return translatedToOrigin(scaled).cropped(to: target)
    }

    // Reconstruction filters (Lanczos, unsharp, noise reduction) read pixels
    // outside the image extent near all four borders. Out-of-bounds taps are
    // transparent black and appear as a dark seam after Smart HD contrast.
    private static func paddedForFilter(_ image: CIImage, margin: CGFloat = 12) -> CIImage {
        image.clampedToExtent().cropped(to: image.extent.insetBy(dx: -margin, dy: -margin))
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

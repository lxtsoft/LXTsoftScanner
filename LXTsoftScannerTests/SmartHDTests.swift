import XCTest
import UIKit
@testable import LXTsoftScanner

final class SmartHDTests: XCTestCase {
    func testSmartHDPreservesTextAndProducesCleanBackground() throws {
        let source = makeSyntheticPage()
        let output = ImageProcessingService.render(
            filter: .smartHD,
            original: source,
            maxDimension: 1600
        )

        let metrics = try ImageMetrics(image: output)
        print("SmartHD metrics: mean=\(metrics.mean) stddev=\(metrics.standardDeviation) dark=\(metrics.darkRatio)")

        XCTAssertGreaterThanOrEqual(output.size.width, 1)
        XCTAssertGreaterThanOrEqual(output.size.height, 1)
        XCTAssertGreaterThan(metrics.mean, 210, "SmartHD should brighten the paper background")
        XCTAssertLessThan(metrics.mean, 254.5, "SmartHD must not erase the entire page")
        XCTAssertGreaterThan(metrics.standardDeviation, 18, "Text and annotations must remain visible")
        XCTAssertGreaterThan(metrics.darkRatio, 0.002, "Dark strokes must remain after processing")

        let attachment = XCTAttachment(image: output)
        attachment.name = "smart-hd-output.jpg"
        attachment.lifetime = .keepAlways
        add(attachment)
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
    let mean: Double
    let standardDeviation: Double
    let darkRatio: Double

    init(image: UIImage) throws {
        guard let cgImage = image.cgImage else {
            throw NSError(domain: "SmartHDTests", code: 1)
        }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "SmartHDTests", code: 2)
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var sum = 0.0
        var squareSum = 0.0
        var darkCount = 0
        let count = width * height
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let value = 0.2126 * Double(pixels[offset])
                + 0.7152 * Double(pixels[offset + 1])
                + 0.0722 * Double(pixels[offset + 2])
            sum += value
            squareSum += value * value
            if value < 100 { darkCount += 1 }
        }
        mean = sum / Double(count)
        let variance = max(0, squareSum / Double(count) - mean * mean)
        standardDeviation = sqrt(variance)
        darkRatio = Double(darkCount) / Double(count)
    }
}


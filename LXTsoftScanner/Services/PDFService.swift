import Foundation
import UIKit
import PDFKit

enum PDFPaperSize: String, CaseIterable, Identifiable {
    case a4
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: return "A4"
        case .auto: return "跟随页面"
        }
    }
}

enum PDFServiceError: LocalizedError {
    case noPages
    case invalidDocument

    var errorDescription: String? {
        switch self {
        case .noPages: return "文档里还没有可导出的页面。"
        case .invalidDocument: return "PDF 文件无法读取。"
        }
    }
}

struct PDFExportOptions {
    var paperSize: PDFPaperSize = .a4
    var includeWatermark: Bool = true
    var jpegQuality: CGFloat = 0.90
}

enum PDFService {
    static func makePDF(
        title: String,
        pages: [(page: ScanPage, image: UIImage)],
        watermark: WatermarkConfiguration,
        options: PDFExportOptions = PDFExportOptions()
    ) throws -> URL {
        guard !pages.isEmpty else { throw PDFServiceError.noPages }

        let firstSize = pages.first?.image.size ?? CGSize(width: 595.2, height: 841.8)
        let pageRect: CGRect
        if options.paperSize == .auto {
            pageRect = CGRect(origin: .zero, size: firstSize)
        } else {
            pageRect = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        }

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { context in
            for item in pages {
                let currentRect = options.paperSize == .auto
                    ? CGRect(origin: .zero, size: item.image.size)
                    : pageRect
                context.beginPage(withBounds: currentRect, pageInfo: [:])
                UIColor.white.setFill()
                UIRectFill(currentRect)

                let image = ImageProcessingService.render(
                    page: item.page,
                    original: item.image,
                    maxDimension: 4032,
                    includeAnnotations: true,
                    watermark: options.includeWatermark ? watermark : nil
                )
                let contentRect = options.paperSize == .a4
                    ? currentRect.insetBy(dx: 18, dy: 18)
                    : currentRect
                let scale = min(contentRect.width / image.size.width, contentRect.height / image.size.height)
                let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let drawRect = CGRect(
                    x: contentRect.midX - drawSize.width / 2,
                    y: contentRect.midY - drawSize.height / 2,
                    width: drawSize.width,
                    height: drawSize.height
                )
                image.draw(in: drawRect)
            }
        }

        let safeTitle = sanitizedFileName(title.isEmpty ? "扫描文档" : title)
        let url = exportsDirectory().appendingPathComponent("\(safeTitle)-\(shortID()).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func makeLongImage(
        pages: [(page: ScanPage, image: UIImage)],
        maxDimension: CGFloat = 12000
    ) throws -> URL {
        guard !pages.isEmpty else { throw PDFServiceError.noPages }
        let images = pages.map {
            ImageProcessingService.render(page: $0.page, original: $0.image, maxDimension: 2400)
        }
        let targetWidth = min(images.map(\.size.width).max() ?? 1240, 1800)
        let scaled = images.map { image -> UIImage in
            let scale = targetWidth / max(image.size.width, 1)
            let size = CGSize(width: targetWidth, height: max(1, image.size.height * scale))
            return UIGraphicsImageRenderer(size: size).image { _ in
                UIColor.white.setFill()
                UIRectFill(CGRect(origin: .zero, size: size))
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        let totalHeight = scaled.reduce(CGFloat.zero) { $0 + $1.size.height }
        let outputScale = min(1, maxDimension / max(totalHeight, 1))
        let outputSize = CGSize(width: targetWidth * outputScale, height: totalHeight * outputScale)
        let output = UIGraphicsImageRenderer(size: outputSize).image { _ in
            var y: CGFloat = 0
            for image in scaled {
                let height = image.size.height * outputScale
                image.draw(in: CGRect(x: 0, y: y, width: image.size.width * outputScale, height: height))
                y += height
            }
        }
        guard let data = output.jpegData(compressionQuality: 0.92) else {
            throw PDFServiceError.invalidDocument
        }
        let url = exportsDirectory().appendingPathComponent("长图-\(shortID()).jpg")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func mergePDFs(_ urls: [URL]) throws -> URL {
        guard !urls.isEmpty else { throw PDFServiceError.invalidDocument }
        let output = PDFDocument()
        var pageIndex = 0
        for url in urls {
            guard let document = PDFDocument(url: url) else { continue }
            for index in 0..<document.pageCount {
                if let page = document.page(at: index) {
                    output.insert(page, at: pageIndex)
                    pageIndex += 1
                }
            }
        }
        guard pageIndex > 0 else { throw PDFServiceError.invalidDocument }
        let url = exportsDirectory().appendingPathComponent("合并-\(shortID()).pdf")
        guard output.write(to: url) else { throw PDFServiceError.invalidDocument }
        return url
    }

    static func pageCount(of url: URL) -> Int {
        PDFDocument(url: url)?.pageCount ?? 0
    }

    static func extractPDFPage(_ url: URL, pageIndex: Int) throws -> URL {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw PDFServiceError.invalidDocument
        }
        guard document.pageCount > pageIndex, pageIndex >= 0, let page = document.page(at: pageIndex) else {
            throw PDFServiceError.invalidDocument
        }
        let single = PDFDocument()
        single.insert(page, at: 0)
        let baseName = sanitizedFileName(url.deletingPathExtension().lastPathComponent)
        let output = exportsDirectory().appendingPathComponent("\(baseName)-第\(pageIndex + 1)页-\(shortID()).pdf")
        guard single.write(to: output) else { throw PDFServiceError.invalidDocument }
        return output
    }

    static func splitPDF(_ url: URL, range: ClosedRange<Int>? = nil) throws -> [URL] {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw PDFServiceError.invalidDocument
        }
        let indices: [Int]
        if let range {
            let lower = max(0, range.lowerBound)
            let upper = min(document.pageCount - 1, range.upperBound)
            guard lower <= upper else { throw PDFServiceError.invalidDocument }
            indices = Array(lower...upper)
        } else {
            indices = Array(0..<document.pageCount)
        }
        var outputURLs: [URL] = []
        for index in indices {
            guard let page = document.page(at: index) else { continue }
            let single = PDFDocument()
            single.insert(page, at: 0)
            let output = exportsDirectory().appendingPathComponent("拆分-\(index + 1)-\(shortID()).pdf")
            if single.write(to: output) {
                outputURLs.append(output)
            }
        }
        return outputURLs
    }


    static func compressPDF(
        _ url: URL,
        maxDimension: CGFloat = 2200,
        jpegQuality: CGFloat = 0.66
    ) throws -> URL {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else {
            throw PDFServiceError.invalidDocument
        }

        let firstBounds = document.page(at: 0)?.bounds(for: .mediaBox)
            ?? CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let renderer = UIGraphicsPDFRenderer(bounds: firstBounds)
        let data = renderer.pdfData { context in
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                context.beginPage(withBounds: bounds, pageInfo: [:])

                let longest = max(bounds.width, bounds.height)
                let scale = min(2.2, maxDimension / max(longest, 1))
                let imageSize = CGSize(
                    width: max(1, bounds.width * scale),
                    height: max(1, bounds.height * scale)
                )
                let rendered = UIGraphicsImageRenderer(size: imageSize).image { imageContext in
                    UIColor.white.setFill()
                    UIRectFill(CGRect(origin: .zero, size: imageSize))
                    imageContext.cgContext.translateBy(x: 0, y: imageSize.height)
                    imageContext.cgContext.scaleBy(x: scale, y: -scale)
                    page.draw(with: .mediaBox, to: imageContext.cgContext)
                }
                guard
                    let compressedData = rendered.jpegData(compressionQuality: max(0.35, min(jpegQuality, 0.9))),
                    let compressedImage = UIImage(data: compressedData)
                else { continue }
                compressedImage.draw(in: bounds)
            }
        }

        let baseName = sanitizedFileName(url.deletingPathExtension().lastPathComponent)
        let output = exportsDirectory().appendingPathComponent("\(baseName)-压缩-\(shortID()).pdf")
        try data.write(to: output, options: .atomic)
        return output
    }

    static func pdfPageImages(from url: URL) throws -> [UIImage] {
        guard let document = PDFDocument(url: url) else { throw PDFServiceError.invalidDocument }
        var images: [UIImage] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let scale: CGFloat = 2.5
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let image = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.white.setFill()
                UIRectFill(CGRect(origin: .zero, size: size))
                context.cgContext.translateBy(x: 0, y: size.height)
                context.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: context.cgContext)
            }
            images.append(image)
        }
        return images
    }

    static func exportsDirectory() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = documents.appendingPathComponent("LXTsoft导出", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func sanitizedFileName(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "扫描文档" : cleaned
    }

    private static func shortID() -> String {
        String(UUID().uuidString.prefix(8))
    }
}

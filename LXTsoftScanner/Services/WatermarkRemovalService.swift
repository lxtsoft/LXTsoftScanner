import UIKit

struct WatermarkRemovalStroke {
    let points: [CGPoint]
    let widthFraction: CGFloat
}

enum WatermarkRemovalError: LocalizedError {
    case invalidImage
    case emptyMask
    case processingFailed

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            return "无法读取这张图片。"
        case .emptyMask:
            return "请先涂抹需要去除的水印区域。"
        case .processingFailed:
            return "去水印处理失败，请缩小涂抹范围后重试。"
        }
    }
}

enum WatermarkRemovalService {
    private struct PixelBounds {
        var minX: Int
        var minY: Int
        var maxX: Int
        var maxY: Int
    }

    static func remove(
        from image: UIImage,
        strokes: [WatermarkRemovalStroke],
        maxDimension: CGFloat = 4096
    ) throws -> UIImage {
        let validStrokes = strokes.filter { !$0.points.isEmpty }
        guard !validStrokes.isEmpty else { throw WatermarkRemovalError.emptyMask }

        let prepared = normalizedImage(image, maxDimension: maxDimension)
        guard let source = prepared.cgImage else { throw WatermarkRemovalError.invalidImage }
        let width = source.width
        let height = source.height
        guard width > 0, height > 0 else { throw WatermarkRemovalError.invalidImage }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let rendered = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw WatermarkRemovalError.processingFailed }

        var mask = [UInt8](repeating: 0, count: width * height)
        let maskDrawn = mask.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }

            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setStrokeColor(gray: 1, alpha: 1)
            context.setFillColor(gray: 1, alpha: 1)
            context.setLineCap(.round)
            context.setLineJoin(.round)

            let minimumDimension = CGFloat(min(width, height))
            for stroke in validStrokes {
                let lineWidth = max(2, stroke.widthFraction * minimumDimension)
                let points = stroke.points.map {
                    CGPoint(
                        x: min(max($0.x, 0), 1) * CGFloat(width),
                        y: (1 - min(max($0.y, 0), 1)) * CGFloat(height)
                    )
                }
                if points.count == 1, let point = points.first {
                    let radius = lineWidth / 2
                    context.fillEllipse(in: CGRect(
                        x: point.x - radius,
                        y: point.y - radius,
                        width: lineWidth,
                        height: lineWidth
                    ))
                    continue
                }

                context.setLineWidth(lineWidth)
                context.beginPath()
                context.move(to: points[0])
                for point in points.dropFirst() {
                    context.addLine(to: point)
                }
                context.strokePath()
            }
            return true
        }
        guard maskDrawn else { throw WatermarkRemovalError.processingFailed }
        guard var bounds = maskBounds(mask, width: width, height: height) else {
            throw WatermarkRemovalError.emptyMask
        }

        let padding = max(24, Int(sqrt(Double(width * height)) * 0.012))
        bounds.minX = max(0, bounds.minX - padding)
        bounds.minY = max(0, bounds.minY - padding)
        bounds.maxX = min(width - 1, bounds.maxX + padding)
        bounds.maxY = min(height - 1, bounds.maxY + padding)
        let localWidth = bounds.maxX - bounds.minX + 1
        let localHeight = bounds.maxY - bounds.minY + 1

        var localPixels = [UInt8](repeating: 0, count: localWidth * localHeight * 4)
        var localMask = [UInt8](repeating: 0, count: localWidth * localHeight)
        for y in 0..<localHeight {
            let sourceY = bounds.minY + y
            let sourcePixelOffset = (sourceY * width + bounds.minX) * 4
            let targetPixelOffset = y * localWidth * 4
            localPixels.replaceSubrange(
                targetPixelOffset..<(targetPixelOffset + localWidth * 4),
                with: pixels[sourcePixelOffset..<(sourcePixelOffset + localWidth * 4)]
            )
            let sourceMaskOffset = sourceY * width + bounds.minX
            let targetMaskOffset = y * localWidth
            localMask.replaceSubrange(
                targetMaskOffset..<(targetMaskOffset + localWidth),
                with: mask[sourceMaskOffset..<(sourceMaskOffset + localWidth)]
            )
        }

        fillMaskedPixels(in: &localPixels, mask: &localMask, width: localWidth, height: localHeight)

        for y in 0..<localHeight {
            let targetY = bounds.minY + y
            let targetPixelOffset = (targetY * width + bounds.minX) * 4
            let sourcePixelOffset = y * localWidth * 4
            pixels.replaceSubrange(
                targetPixelOffset..<(targetPixelOffset + localWidth * 4),
                with: localPixels[sourcePixelOffset..<(sourcePixelOffset + localWidth * 4)]
            )
        }

        let output = pixels.withUnsafeMutableBytes { raw -> CGImage? in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return nil }
            return context.makeImage()
        }
        guard let output else { throw WatermarkRemovalError.processingFailed }
        return UIImage(cgImage: output)
    }

    private static func normalizedImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else { return image }
        let scale = min(1, maxDimension / max(pixelWidth, pixelHeight))
        let targetSize = CGSize(
            width: max(1, floor(pixelWidth * scale)),
            height: max(1, floor(pixelHeight * scale))
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private static func maskBounds(_ mask: [UInt8], width: Int, height: Int) -> PixelBounds? {
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            let offset = y * width
            for x in 0..<width where mask[offset + x] != 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return PixelBounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }

    private static func fillMaskedPixels(
        in pixels: inout [UInt8],
        mask: inout [UInt8],
        width: Int,
        height: Int
    ) {
        let directions = [
            (-1, -1), (0, -1), (1, -1),
            (-1, 0),             (1, 0),
            (-1, 1),  (0, 1),  (1, 1)
        ]
        var known = [UInt8](repeating: 0, count: width * height)
        var originalMask = [UInt8](repeating: 0, count: width * height)
        var totalKnown = 0
        for index in 0..<(width * height) {
            if mask[index] == 0 {
                known[index] = 1
                totalKnown += 1
            } else {
                originalMask[index] = 1
            }
        }
        guard totalKnown > 0 else { return }

        var queue: [Int] = []
        var queued = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                guard known[index] == 0 else { continue }
                if directions.contains(where: { direction in
                    let nx = x + direction.0
                    let ny = y + direction.1
                    return nx >= 0 && nx < width && ny >= 0 && ny < height && known[ny * width + nx] == 1
                }) {
                    queue.append(index)
                    queued[index] = 1
                }
            }
        }

        let rayLimit = max(6, min(18, Int(sqrt(Double(width * height)) * 0.06)))
        var head = 0
        while head < queue.count {
            let index = queue[head]
            head += 1
            guard known[index] == 0 else { continue }
            let x = index % width
            let y = index / width
            var red = 0.0
            var green = 0.0
            var blue = 0.0
            var alpha = 0.0
            var weightTotal = 0.0

            for direction in directions {
                for distance in 1...rayLimit {
                    let nx = x + direction.0 * distance
                    let ny = y + direction.1 * distance
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { break }
                    let sampleIndex = ny * width + nx
                    guard known[sampleIndex] == 1 else { continue }
                    let offset = sampleIndex * 4
                    let weight = 1.0 / Double(distance * distance)
                    red += Double(pixels[offset]) * weight
                    green += Double(pixels[offset + 1]) * weight
                    blue += Double(pixels[offset + 2]) * weight
                    alpha += Double(pixels[offset + 3]) * weight
                    weightTotal += weight
                    break
                }
            }

            if weightTotal > 0 {
                let offset = index * 4
                pixels[offset] = UInt8(clamping: Int(red / weightTotal))
                pixels[offset + 1] = UInt8(clamping: Int(green / weightTotal))
                pixels[offset + 2] = UInt8(clamping: Int(blue / weightTotal))
                pixels[offset + 3] = UInt8(clamping: Int(alpha / weightTotal))
                known[index] = 1
            }

            for direction in directions {
                let nx = x + direction.0
                let ny = y + direction.1
                guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                let neighbor = ny * width + nx
                if known[neighbor] == 0 && queued[neighbor] == 0 {
                    queued[neighbor] = 1
                    queue.append(neighbor)
                }
            }
        }

        for _ in 0..<6 {
            var next = pixels
            for y in 1..<(height - 1) {
                for x in 1..<(width - 1) {
                    let index = y * width + x
                    guard originalMask[index] == 1 else { continue }
                    var red = 0
                    var green = 0
                    var blue = 0
                    var alpha = 0
                    for dy in -1...1 {
                        for dx in -1...1 where dx != 0 || dy != 0 {
                            let offset = ((y + dy) * width + x + dx) * 4
                            red += Int(pixels[offset])
                            green += Int(pixels[offset + 1])
                            blue += Int(pixels[offset + 2])
                            alpha += Int(pixels[offset + 3])
                        }
                    }
                    let offset = index * 4
                    next[offset] = UInt8(red / 8)
                    next[offset + 1] = UInt8(green / 8)
                    next[offset + 2] = UInt8(blue / 8)
                    next[offset + 3] = UInt8(alpha / 8)
                }
            }
            pixels = next
        }
    }
}

import Foundation
import UIKit
import Vision

enum OCRServiceError: LocalizedError {
    case imageUnavailable
    case noText

    var errorDescription: String? {
        switch self {
        case .imageUnavailable: return "无法读取这一页图片。"
        case .noText: return "没有识别到可编辑文字。"
        }
    }
}

struct OCRResult {
    let text: String
    let confidence: Float
}

enum OCRService {
    static func recognize(_ image: UIImage) async throws -> OCRResult {
        guard let cgImage = image.cgImage else {
            throw OCRServiceError.imageUnavailable
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["zh-Hans", "en-US"]
                request.minimumTextHeight = 0.006

                do {
                    let handler = VNImageRequestHandler(
                        cgImage: cgImage,
                        orientation: .up,
                        options: [:]
                    )
                    try handler.perform([request])
                    let observations = (request.results ?? []).sorted(by: readingOrder)
                    let candidates = observations.compactMap { $0.topCandidates(1).first }
                    let text = candidates.map(\.string).joined(separator: "\n")
                    let confidence = candidates.isEmpty
                        ? 0
                        : candidates.reduce(Float.zero) { $0 + $1.confidence } / Float(candidates.count)

                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        continuation.resume(throwing: OCRServiceError.noText)
                    } else {
                        continuation.resume(returning: OCRResult(text: text, confidence: confidence))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func readingOrder(_ left: VNRecognizedTextObservation, _ right: VNRecognizedTextObservation) -> Bool {
        let leftBox = left.boundingBox
        let rightBox = right.boundingBox
        if abs(leftBox.midY - rightBox.midY) > 0.012 {
            return leftBox.midY > rightBox.midY
        }
        return leftBox.minX < rightBox.minX
    }
}

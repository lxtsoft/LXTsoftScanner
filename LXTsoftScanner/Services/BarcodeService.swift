import Foundation
import UIKit
import Vision

struct BarcodeResult: Identifiable {
    let id = UUID()
    let value: String
    let symbology: String
}

enum BarcodeService {
    static func recognize(in image: UIImage) throws -> [BarcodeResult] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr, .ean13, .ean8, .code128, .code39, .code93, .upce, .pdf417, .dataMatrix, .aztec]
        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up)
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let value = observation.payloadStringValue else { return nil }
            return BarcodeResult(value: value, symbology: observation.symbology.rawValue)
        }
    }
}

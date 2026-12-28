import Foundation
import Photos
import UIKit

enum PhotoLibraryServiceError: LocalizedError {
    case noImages
    case permissionDenied
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .noImages: return "没有可保存的图片。"
        case .permissionDenied: return "没有照片写入权限，请在系统设置中允许添加照片。"
        case .saveFailed: return "保存到照片失败，请重试。"
        }
    }
}

enum PhotoLibraryService {
    static func save(_ images: [UIImage]) async throws {
        guard !images.isEmpty else { throw PhotoLibraryServiceError.noImages }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryServiceError.permissionDenied
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                for image in images {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? PhotoLibraryServiceError.saveFailed)
                }
            }
        }
    }
}

import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// 업로드 전 리사이징·압축이 완료된 미션 인증 이미지 결과.
struct PreparedMissionPhoto: Sendable {
    let previewImage: UIImage
    let jpegData: Data
    let base64String: String
    let pixelWidth: Int
    let pixelHeight: Int

    var byteCount: Int { jpegData.count }

    var formattedSizeBadge: String {
        let kb = max(1, Int((Double(byteCount) / 1024.0).rounded()))
        return "\(pixelWidth)×\(pixelHeight)px · \(kb)KB"
    }
}

enum MissionImageProcessingError: LocalizedError, Sendable {
    case invalidImageData
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidImageData:
            "선택한 이미지를 불러올 수 없습니다. 다른 사진을 선택해 주세요."
        case .encodingFailed:
            "이미지를 JPEG로 압축하는 중 오류가 발생했습니다."
        }
    }
}

/// ImageIO 기반 오프-메인스레드 다운샘플링·압축 프로세서.
/// 업로드 전 최대 768×768 픽셀로 리사이징하고 JPEG 압축하여 네트워크 전송량과 AI 판별 지연을 최소화합니다.
actor MissionImageProcessor {
    static let shared = MissionImageProcessor()

    static let maxPixelDimension: CGFloat = 768
    static let defaultCompressionQuality: CGFloat = 0.78

    /// 원본 이미지 Data(PhotosPicker / 파일 등)를 EXIF 방향을 유지하며 최대 768×768px JPEG로 변환합니다.
    func prepareForUpload(
        data: Data,
        maxPixelSize: CGFloat = MissionImageProcessor.maxPixelDimension,
        compressionQuality: CGFloat = MissionImageProcessor.defaultCompressionQuality
    ) throws -> PreparedMissionPhoto {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            throw MissionImageProcessingError.invalidImageData
        }

        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) else {
            throw MissionImageProcessingError.invalidImageData
        }

        let resizedUIImage = UIImage(cgImage: cgImage)
        guard let jpegData = compressJPEG(image: resizedUIImage, initialQuality: compressionQuality) else {
            throw MissionImageProcessingError.encodingFailed
        }

        return PreparedMissionPhoto(
            previewImage: resizedUIImage,
            jpegData: jpegData,
            base64String: jpegData.base64EncodedString(),
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
    }

    /// UIImage(카메라 촬영 등)를 최대 768×768px JPEG로 리사이징·압축합니다.
    func prepareForUpload(
        image: UIImage,
        maxPixelSize: CGFloat = MissionImageProcessor.maxPixelDimension,
        compressionQuality: CGFloat = MissionImageProcessor.defaultCompressionQuality
    ) throws -> PreparedMissionPhoto {
        if let rawJPEG = image.jpegData(compressionQuality: 0.92) {
            return try prepareForUpload(
                data: rawJPEG,
                maxPixelSize: maxPixelSize,
                compressionQuality: compressionQuality
            )
        }

        let targetSize = scaledPixelSize(
            width: image.size.width * image.scale,
            height: image.size.height * image.scale,
            maxDimension: maxPixelSize
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }

        guard let jpegData = compressJPEG(image: rendered, initialQuality: compressionQuality) else {
            throw MissionImageProcessingError.encodingFailed
        }

        return PreparedMissionPhoto(
            previewImage: rendered,
            jpegData: jpegData,
            base64String: jpegData.base64EncodedString(),
            pixelWidth: Int(targetSize.width.rounded()),
            pixelHeight: Int(targetSize.height.rounded())
        )
    }

    private func compressJPEG(image: UIImage, initialQuality: CGFloat) -> Data? {
        // 기본 품질(0.78)로 인코딩하고 350KB를 넘으면 한 단계 더 경량화
        guard let initial = image.jpegData(compressionQuality: initialQuality) else {
            return nil
        }
        if initial.count <= 350 * 1024 {
            return initial
        }
        return image.jpegData(compressionQuality: 0.62) ?? initial
    }

    private func scaledPixelSize(width: CGFloat, height: CGFloat, maxDimension: CGFloat) -> CGSize {
        let longest = max(width, height)
        guard longest > maxDimension, longest > 0 else {
            return CGSize(width: max(1, width), height: max(1, height))
        }
        let ratio = maxDimension / longest
        return CGSize(
            width: max(1, (width * ratio).rounded()),
            height: max(1, (height * ratio).rounded())
        )
    }
}

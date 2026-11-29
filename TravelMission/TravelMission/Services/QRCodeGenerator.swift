import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// CoreImage(`CIQRCodeGenerator`) 기반 고대비 QR 코드 이미지 생성기.
/// 다크 모드에서도 카메라 인식이 정확하도록 선명한 픽셀 스케일링과 화이트 여백을 유지합니다.
nonisolated enum QRCodeGenerator {
    static func makeQRCodeImage(
        from payload: String,
        scale: CGFloat = 10,
        correctionLevel: String = "M"
    ) -> UIImage? {
        guard let data = payload.data(using: .utf8) else { return nil }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = correctionLevel

        guard let outputImage = filter.outputImage else { return nil }

        let clampedScale = max(scale, 4)
        let transformed = outputImage.transformed(
            by: CGAffineTransform(scaleX: clampedScale, y: clampedScale)
        )

        let context = CIContext()
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

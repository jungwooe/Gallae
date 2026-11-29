import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Photos
import UIKit

// MARK: - 리캡 MP4 내보내기 오류 정의 (한국어 안내)

nonisolated enum RecapExportError: LocalizedError, Sendable {
    case emptySlides
    case writerInitializationFailed
    case pixelBufferCreationFailed
    case videoEncodingFailed(String)
    case audioMuxFailed
    case photoLibraryPermissionDenied
    case photoLibrarySaveFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptySlides:
            "영상으로 만들 추억 사진이 없어요. 먼저 미션 인증 사진을 추가해 주세요."
        case .writerInitializationFailed:
            "영상 인코더를 초기화하지 못했어요. 잠시 후 다시 시도해 주세요."
        case .pixelBufferCreationFailed:
            "영상 프레임을 렌더링할 메모리를 준비하지 못했어요."
        case .videoEncodingFailed(let detail):
            "MP4 영상을 인코딩하는 중 문제가 발생했어요. (\(detail))"
        case .audioMuxFailed:
            "배경 음악을 영상에 합성하는 중 오류가 발생했어요."
        case .photoLibraryPermissionDenied:
            "사진 앨범 저장 권한이 꺼져 있어요. 설정에서 '사진 추가 전용' 권한을 허용해 주세요."
        case .photoLibrarySaveFailed(let detail):
            "사진 앨범에 영상을 저장하지 못했어요. (\(detail))"
        }
    }
}

// MARK: - AVFoundation 기반 9:16 HD MP4 리캡 영상 익스포터

/// 수집된 미션 인증 사진들에 트랜지션(크로스 디졸브·켄 번즈·필름 슬라이드)과
/// 로컬 합성 배경 음악을 입혀 1080×1920 H.264 MP4로 내보내고 사진 앨범에 저장합니다.
actor RecapVideoExporter {
    static let shared = RecapVideoExporter()

    struct ExportSlideInput: Sendable {
        let placeName: String
        let regionName: String
        let dayNumber: Int
        let stopOrder: Int
        let aiComment: String?
        let capturedBy: String
        let jpegData: Data
    }

    private let videoWidth = 1080
    private let videoHeight = 1920
    private let fps: Int32 = 30
    private let secondsPerSlide: Double = 3.0
    private let transitionSeconds: Double = 0.5

    /// 슬라이드 배열을 MP4 파일로 렌더링하고 배경음악을 합성해 최종 로컬 파일 URL을 반환합니다.
    func exportRecapMP4(
        slides: [ExportSlideInput],
        regionTitle: String,
        transition: RecapTransitionStyle,
        musicTrack: RecapMusicTrack,
        onProgress: @Sendable (Double) -> Void
    ) async throws -> URL {
        guard !slides.isEmpty else {
            throw RecapExportError.emptySlides
        }

        let decodedImages: [CGImage] = slides.compactMap { input in
            UIImage(data: input.jpegData)?.cgImage
        }
        guard decodedImages.count == slides.count else {
            throw RecapExportError.videoEncodingFailed("일부 이미지 형식을 읽을 수 없습니다")
        }

        let rawVideoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("travel_recap_raw_\(UUID().uuidString.lowercased()).mp4")
        if FileManager.default.fileExists(atPath: rawVideoURL.path) {
            try? FileManager.default.removeItem(at: rawVideoURL)
        }

        onProgress(0.05)

        // 1) 비디오 트랙 렌더링 (AVAssetWriter + PixelBufferAdaptor)
        try await renderVideoFrames(
            slides: slides,
            cgImages: decodedImages,
            regionTitle: regionTitle,
            transition: transition,
            outputURL: rawVideoURL,
            onProgress: { videoRatio in
                let mapped = musicTrack.hasAudio ? (0.05 + videoRatio * 0.75) : (0.05 + videoRatio * 0.92)
                onProgress(mapped)
            }
        )

        guard musicTrack.hasAudio else {
            onProgress(1.0)
            return rawVideoURL
        }

        // 2) 배경 음악 합성 + AVMutableComposition 최종 MP4 머지
        let totalDuration = Double(slides.count) * secondsPerSlide
        guard let audioURL = try RecapAudioSynthesizer.synthesizeTrack(musicTrack, durationSeconds: totalDuration) else {
            onProgress(1.0)
            return rawVideoURL
        }

        onProgress(0.84)

        let finalURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TravelMission_Recap_\(Int(Date().timeIntervalSince1970)).mp4")
        if FileManager.default.fileExists(atPath: finalURL.path) {
            try? FileManager.default.removeItem(at: finalURL)
        }

        try await muxVideoAndAudio(videoURL: rawVideoURL, audioURL: audioURL, outputURL: finalURL)
        try? FileManager.default.removeItem(at: rawVideoURL)
        onProgress(1.0)
        return finalURL
    }

    /// 완성된 MP4 파일을 사용자의 iOS 사진 앨범에 저장합니다.
    func saveVideoToPhotoLibrary(fileURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw RecapExportError.photoLibraryPermissionDenied
        }

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            }
        } catch {
            throw RecapExportError.photoLibrarySaveFailed(error.localizedDescription)
        }
    }

    // MARK: - Private Video Renderer

    private func renderVideoFrames(
        slides: [ExportSlideInput],
        cgImages: [CGImage],
        regionTitle: String,
        transition: RecapTransitionStyle,
        outputURL: URL,
        onProgress: @Sendable (Double) -> Void
    ) async throws {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        } catch {
            throw RecapExportError.writerInitializationFailed
        }

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: videoWidth,
            AVVideoHeightKey: videoHeight,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 6_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)

        guard writer.canAdd(writerInput) else {
            throw RecapExportError.writerInitializationFailed
        }
        let receiver = writer.inputPixelBufferReceiver(
            for: writerInput,
            pixelBufferAttributes: nil
        )

        do {
            try writer.start()
        } catch {
            throw RecapExportError.videoEncodingFailed(error.localizedDescription)
        }
        writer.startSession(atSourceTime: .zero)

        let framesPerSlide = Int((secondsPerSlide * Double(fps)).rounded())
        let transitionFrames = Int((transitionSeconds * Double(fps)).rounded())
        let totalFrames = slides.count * framesPerSlide

        for frameIdx in 0..<totalFrames {
            let slideIdx = min(slides.count - 1, frameIdx / framesPerSlide)
            let frameInSlide = frameIdx % framesPerSlide
            let slideProgress = Double(frameInSlide) / Double(max(1, framesPerSlide - 1))

            let nextSlideIdx = slideIdx + 1 < slides.count ? slideIdx + 1 : nil
            let transitionStartFrame = framesPerSlide - transitionFrames
            var transitionAlpha: Double = 0.0
            if nextSlideIdx != nil, frameInSlide >= transitionStartFrame {
                transitionAlpha = Double(frameInSlide - transitionStartFrame) / Double(max(1, transitionFrames))
            }

            guard let pixelBuffer = createFramePixelBuffer(
                currentImage: cgImages[slideIdx],
                nextImage: nextSlideIdx.map { cgImages[$0] },
                slide: slides[slideIdx],
                slideIndex: slideIdx,
                totalSlides: slides.count,
                regionTitle: regionTitle,
                slideProgress: slideProgress,
                transition: transition,
                transitionAlpha: transitionAlpha
            ) else {
                throw RecapExportError.pixelBufferCreationFailed
            }

            let presentationTime = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
            let readOnlyBuffer = CVReadOnlyPixelBuffer(unsafeBuffer: pixelBuffer)
            do {
                try await receiver.append(readOnlyBuffer, with: presentationTime)
            } catch {
                throw RecapExportError.videoEncodingFailed(error.localizedDescription)
            }

            if frameIdx % 5 == 0 || frameIdx == totalFrames - 1 {
                onProgress(Double(frameIdx + 1) / Double(totalFrames))
            }
        }

        receiver.finish()
        await writer.finishWriting()

        if writer.status != .completed {
            throw RecapExportError.videoEncodingFailed(writer.error?.localizedDescription ?? "완료 상태 오류")
        }
    }

    private func createFramePixelBuffer(
        currentImage: CGImage,
        nextImage: CGImage?,
        slide: ExportSlideInput,
        slideIndex: Int,
        totalSlides: Int,
        regionTitle: String,
        slideProgress: Double,
        transition: RecapTransitionStyle,
        transitionAlpha: Double
    ) -> CVPixelBuffer? {
        var pixelBufferOut: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            videoWidth,
            videoHeight,
            kCVPixelFormatType_32ARGB,
            attributes as CFDictionary,
            &pixelBufferOut
        )
        guard status == kCVReturnSuccess, let pixelBuffer = pixelBufferOut else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: baseAddress,
            width: videoWidth,
            height: videoHeight,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else {
            return nil
        }

        let canvasSize = CGSize(width: videoWidth, height: videoHeight)
        let canvasRect = CGRect(origin: .zero, size: canvasSize)

        // 배경 베이스
        context.setFillColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
        context.fill(canvasRect)

        // 현재 슬라이드 그리기 (CoreGraphics는 좌하단 원점)
        let zoomScale: CGFloat = (transition == .kenBurns) ? CGFloat(1.0 + slideProgress * 0.09) : CGFloat(1.0 + slideProgress * 0.03)
        let panOffsetX: CGFloat = (transition == .kenBurns)
            ? CGFloat((slideIndex % 2 == 0 ? 1.0 : -1.0) * (slideProgress - 0.5) * 44.0)
            : 0.0

        drawAspectFillImage(
            currentImage,
            in: context,
            canvasRect: canvasRect,
            scale: zoomScale,
            offsetX: transition == .filmSlide ? -CGFloat(transitionAlpha) * canvasSize.width : panOffsetX,
            alpha: transition == .filmSlide ? 1.0 : CGFloat(1.0 - transitionAlpha)
        )

        // 다음 슬라이드 트랜지션 합성
        if let nextImage, transitionAlpha > 0.001 {
            let nextOffsetX: CGFloat = transition == .filmSlide
                ? CGFloat(1.0 - transitionAlpha) * canvasSize.width
                : 0.0
            let nextAlpha: CGFloat = transition == .filmSlide ? 1.0 : CGFloat(transitionAlpha)
            drawAspectFillImage(
                nextImage,
                in: context,
                canvasRect: canvasRect,
                scale: 1.0,
                offsetX: nextOffsetX,
                alpha: nextAlpha
            )
        }

        // 하단 그라디언트 비네팅 (텍스트 가독성 확보)
        let vignetteColors = [
            UIColor.black.withAlphaComponent(0.78).cgColor,
            UIColor.black.withAlphaComponent(0.28).cgColor,
            UIColor.clear.cgColor
        ] as CFArray
        if let vignette = CGGradient(colorsSpace: colorSpace, colors: vignetteColors, locations: [0.0, 0.35, 0.62]) {
            context.drawLinearGradient(
                vignette,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: canvasSize.height * 0.62),
                options: []
            )
        }

        // 상단 비네팅 + UIKit 텍스트 오버레이 (좌상단 원점 변환)
        context.saveGState()
        context.translateBy(x: 0, y: canvasSize.height)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        drawEditorialOverlay(
            canvasSize: canvasSize,
            slide: slide,
            slideIndex: slideIndex,
            totalSlides: totalSlides,
            regionTitle: regionTitle,
            slideProgress: slideProgress
        )
        UIGraphicsPopContext()
        context.restoreGState()

        return pixelBuffer
    }

    private func drawAspectFillImage(
        _ image: CGImage,
        in context: CGContext,
        canvasRect: CGRect,
        scale: CGFloat,
        offsetX: CGFloat,
        alpha: CGFloat
    ) {
        guard alpha > 0.001 else { return }
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        guard imgW > 0, imgH > 0 else { return }

        let fillScale = max(canvasRect.width / imgW, canvasRect.height / imgH) * scale
        let drawW = imgW * fillScale
        let drawH = imgH * fillScale
        let drawRect = CGRect(
            x: (canvasRect.width - drawW) / 2.0 + offsetX,
            y: (canvasRect.height - drawH) / 2.0,
            width: drawW,
            height: drawH
        )

        context.saveGState()
        context.setAlpha(alpha)
        context.interpolationQuality = .high
        context.draw(image, in: drawRect)
        context.restoreGState()
    }

    private func drawEditorialOverlay(
        canvasSize: CGSize,
        slide: ExportSlideInput,
        slideIndex: Int,
        totalSlides: Int,
        regionTitle: String,
        slideProgress: Double
    ) {
        // 상단 스토리 세그먼트 프로그레스 바
        let topMargin: CGFloat = 86
        let sideMargin: CGFloat = 56
        let gap: CGFloat = 12
        let barHeight: CGFloat = 7
        let totalBarWidth = canvasSize.width - sideMargin * 2
        let segWidth = (totalBarWidth - gap * CGFloat(max(0, totalSlides - 1))) / CGFloat(max(1, totalSlides))

        for idx in 0..<totalSlides {
            let x = sideMargin + CGFloat(idx) * (segWidth + gap)
            let trackRect = CGRect(x: x, y: topMargin, width: segWidth, height: barHeight)
            UIColor.white.withAlphaComponent(0.28).setFill()
            UIBezierPath(roundedRect: trackRect, cornerRadius: 4).fill()

            let fillRatio: CGFloat
            if idx < slideIndex {
                fillRatio = 1.0
            } else if idx == slideIndex {
                fillRatio = CGFloat(slideProgress)
            } else {
                fillRatio = 0.0
            }
            if fillRatio > 0 {
                let fillRect = CGRect(x: x, y: topMargin, width: segWidth * fillRatio, height: barHeight)
                UIColor.white.setFill()
                UIBezierPath(roundedRect: fillRect, cornerRadius: 4).fill()
            }
        }

        // 상단 권역 워터마크
        let topTagAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 28, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.88)
        ]
        NSString(string: "TRAVELMISSION · \(regionTitle)").draw(
            at: CGPoint(x: sideMargin, y: topMargin + 30),
            withAttributes: topTagAttrs
        )

        // 하단 에디토리얼 메타 + 장소명 + AI 한 줄 코멘트
        let bottomBaseY = canvasSize.height - 420
        let badgeText = "DAY \(slide.dayNumber) · SPOT #\(slide.stopOrder) · \(slide.capturedBy)"
        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 28, weight: .bold),
            .foregroundColor: UIColor(red: 0.55, green: 0.95, blue: 0.75, alpha: 1.0)
        ]
        NSString(string: badgeText).draw(
            at: CGPoint(x: sideMargin, y: bottomBaseY),
            withAttributes: badgeAttrs
        )

        let placeFont: UIFont = {
            if let serif = UIFont.systemFont(ofSize: 66, weight: .bold).fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: serif, size: 66)
            }
            return UIFont.systemFont(ofSize: 66, weight: .bold)
        }()
        let placeAttrs: [NSAttributedString.Key: Any] = [
            .font: placeFont,
            .foregroundColor: UIColor.white
        ]
        NSString(string: slide.placeName).draw(
            in: CGRect(x: sideMargin, y: bottomBaseY + 46, width: canvasSize.width - sideMargin * 2, height: 100),
            withAttributes: placeAttrs
        )

        if let comment = slide.aiComment, !comment.isEmpty {
            let para = NSMutableParagraphStyle()
            para.lineSpacing = 8
            let commentAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 34, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.90),
                .paragraphStyle: para
            ]
            NSString(string: "“\(comment)”").draw(
                in: CGRect(x: sideMargin, y: bottomBaseY + 150, width: canvasSize.width - sideMargin * 2, height: 170),
                withAttributes: commentAttrs
            )
        }
    }

    // MARK: - Private Audio + Video Muxing

    private func muxVideoAndAudio(videoURL: URL, audioURL: URL, outputURL: URL) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: videoURL)
        let audioAsset = AVURLAsset(url: audioURL)

        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        let videoDuration = try await videoAsset.load(.duration)

        guard let sourceVideoTrack = videoTracks.first,
              let compVideoTrack = composition.addMutableTrack(
                  withMediaType: .video,
                  preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw RecapExportError.audioMuxFailed
        }

        let fullRange = CMTimeRange(start: .zero, duration: videoDuration)
        try compVideoTrack.insertTimeRange(fullRange, of: sourceVideoTrack, at: .zero)

        if let sourceAudioTrack = audioTracks.first,
           let compAudioTrack = composition.addMutableTrack(
               withMediaType: .audio,
               preferredTrackID: kCMPersistentTrackID_Invalid
           ) {
            let audioDuration = try await audioAsset.load(.duration)
            let clampedDuration = CMTimeMinimum(videoDuration, audioDuration)
            try compAudioTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: clampedDuration),
                of: sourceAudioTrack,
                at: .zero
            )
        }

        guard let exportSession = AVAssetExportSession(
            asset: composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw RecapExportError.audioMuxFailed
        }

        exportSession.shouldOptimizeForNetworkUse = true
        try await exportSession.export(to: outputURL, as: .mp4)
    }
}

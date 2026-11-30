import AVKit
import SwiftUI
import UIKit

// MARK: - 재사용 가능한 아카이브 사진 썸네일 로더 (로컬 경로 & 향후 R2 URL 공용)

struct ArchivedPhotoThumbnailView: View {
    let relativePath: String?
    let remoteURLString: String?
    let targetSize: CGSize
    var cornerRadius: CGFloat = 14
    var showGloss: Bool = true
    var fallbackIcon: String = "photo.fill"
    var fallbackTint: Color = .accentColor

    @State private var loadedImage: UIImage?
    @State private var hasAttemptedLoad = false

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var loadTaskKey: String {
        "\(relativePath ?? "")|\(remoteURLString ?? "")|\(Int(targetSize.width))x\(Int(targetSize.height))@\(Int(displayScale))"
    }

    var body: some View {
        ZStack {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                placeholderSurface
            }

            if showGloss, loadedImage != nil {
                LinearGradient(
                    colors: [.white.opacity(0.18), .clear],
                    startPoint: .topLeading,
                    endPoint: .center
                )
                .blendMode(.softLight)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: loadedImage != nil)
        .task(id: loadTaskKey) {
            let image = await ArchivedMediaResolver.loadDownsampledImage(
                relativePath: relativePath,
                remoteURLString: remoteURLString,
                targetSize: targetSize,
                displayScale: displayScale
            )
            loadedImage = image
            hasAttemptedLoad = true
        }
    }

    private var placeholderSurface: some View {
        ZStack {
            LinearGradient(
                colors: [
                    fallbackTint.opacity(0.18),
                    Color(uiColor: .tertiarySystemGroupedBackground)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if hasAttemptedLoad {
                Image(systemName: fallbackIcon)
                    .font(.title3.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(fallbackTint.opacity(0.75))
                    .accessibilityHidden(true)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(fallbackTint)
            }
        }
    }
}

// MARK: - 인증 사진 상세 라이트박스 시트

struct ArchivedPhotoLightboxSheet: View {
    let record: ArchivedMissionRecord
    let regionName: String

    @State private var fullImage: UIImage?
    @State private var appeared = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            ZStack {
                Color(white: 0.06).ignoresSafeArea()

                VStack(spacing: 0) {
                    Spacer(minLength: 8)

                    Group {
                        if let fullImage {
                            Image(uiImage: fullImage)
                                .resizable()
                                .scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                                }
                                .padding(.horizontal, 16)
                                .opacity(appeared ? 1 : 0)
                                .scaleEffect(appeared ? 1 : 0.96)
                                .animation(
                                    reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.78),
                                    value: appeared
                                )
                        } else {
                            ProgressView()
                                .tint(.white)
                                .frame(height: 320)
                        }
                    }

                    Spacer(minLength: 16)

                    // 하단 에디토리얼 캡션 카드
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text("DAY \(record.dayNumber) · SPOT #\(record.stopOrder)")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(Color(red: 0.55, green: 0.95, blue: 0.75))

                            if let actor = record.completedBy, !actor.isEmpty {
                                Text("· \(actor)님 촬영")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.75))
                            }

                            Spacer()

                            if let time = record.formattedCompletedTime {
                                Text(time)
                                    .font(.caption2.weight(.semibold))
                                    .fontDesign(.monospaced)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                        }

                        Text(record.placeName)
                            .font(.title3.weight(.bold))
                            .fontDesign(.serif)
                            .foregroundStyle(.white)

                        if let comment = record.aiComment, !comment.isEmpty {
                            Text("“\(comment)”")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.90))
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "flag.fill")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.55))
                                .accessibilityHidden(true)

                            Text(record.missionContent)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(2)
                        }
                        .padding(.top, 2)
                    }
                    .padding(18)
                    .frame(maxWidth: 640, alignment: .leading)
                    .background(
                        .white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(regionName)
                        .font(.caption.weight(.bold))
                        .fontDesign(.monospaced)
                        .foregroundStyle(.white.opacity(0.84))
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") {
                        dismiss()
                    }
                    .foregroundStyle(.white)
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .task {
                fullImage = await ArchivedMediaResolver.loadDownsampledImage(
                    relativePath: record.photoRelativePath,
                    remoteURLString: record.photoRemoteURLString,
                    targetSize: CGSize(width: 900, height: 1200),
                    displayScale: displayScale
                )
                appeared = true
            }
        }
    }
}

// MARK: - 저장된 리캡 MP4 재생 & 공유 시트

struct RecapVideoPlaybackRequest: Identifiable {
    let id = UUID()
    let videoURL: URL
    let tripTitle: String
    let regionName: String
    let dateText: String
    let transitionTitle: String?
    let musicTitle: String?
}

struct RecapVideoPlayerSheet: View {
    let request: RecapVideoPlaybackRequest

    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    Color(white: 0.06)

                    if let player {
                        VideoPlayer(player: player)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView()
                            .tint(.white)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // 하단 메타데이터 & 공유 바
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(request.tripTitle)
                                .font(.headline.weight(.bold))
                                .fontDesign(.serif)
                                .foregroundStyle(.primary)

                            HStack(spacing: 6) {
                                Text(request.regionName)
                                Text("·")
                                Text(request.dateText)
                                    .fontDesign(.rounded)
                                    .monospacedDigit()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if let transitionTitle = request.transitionTitle {
                            Text(transitionTitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                    }

                    ShareLink(item: request.videoURL) {
                        Label("리캡 영상 공유하기", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(
                                Color.accentColor,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.tactileSelection)
                }
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
            }
            .navigationTitle("저장된 리캡 영상")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") {
                        player?.pause()
                        dismiss()
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: request.videoURL) {
                        Label("공유", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .onAppear {
                let avPlayer = AVPlayer(url: request.videoURL)
                player = avPlayer
                avPlayer.play()
            }
            .onDisappear {
                player?.pause()
                player = nil
            }
        }
    }
}

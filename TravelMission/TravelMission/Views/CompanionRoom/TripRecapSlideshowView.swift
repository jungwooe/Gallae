import PhotosUI
import SwiftData
import SwiftUI
import UIKit

// MARK: - Main View: 여행 종료 추억 리캡 슬라이드쇼 & MP4 내보내기

struct TripRecapSlideshowView: View {
    let room: TravelRoom
    let members: [RoomMember]
    let missions: [RoomMission]
    let verificationComments: [UUID: String]
    let verificationModes: [UUID: MissionVerificationMode]
    let currentMemberName: String
    let mediaStorage: any MissionMediaStoring
    let onTripFinished: (() -> Void)?

    @State private var slides: [RecapSlideItem] = []
    @State private var isLoadingSlides = true
    @State private var currentIndex = 0
    @State private var slideProgress: Double = 0
    @State private var isPlaying = true
    @State private var selectedTransition: RecapTransitionStyle = .kenBurns
    @State private var selectedMusic: RecapMusicTrack = .seochonAcoustic
    @State private var audioPlayer = RecapAudioPlayer()

    @State private var isExporting = false
    @State private var exportProgress: Double = 0
    @State private var exportedVideoURL: URL?
    @State private var savedToPhotosSuccess = false
    @State private var archivedToJournal = false
    @State private var isFinishingTrip = false
    @State private var errorInfo: UserFriendlyErrorInfo?
    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var isImportingPhotos = false
    @State private var celebrationTrigger = 0
    @State private var appeared = false

    @Namespace private var transitionNS
    @Namespace private var musicNS
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared
    private let slideDurationSeconds: Double = 3.2

    init(
        room: TravelRoom,
        members: [RoomMember] = [],
        missions: [RoomMission],
        verificationComments: [UUID: String],
        verificationModes: [UUID: MissionVerificationMode] = [:],
        currentMemberName: String,
        mediaStorage: any MissionMediaStoring = LocalMissionMediaStorage.shared,
        onTripFinished: (() -> Void)? = nil
    ) {
        self.room = room
        self.members = members
        self.missions = missions
        self.verificationComments = verificationComments
        self.verificationModes = verificationModes
        self.currentMemberName = currentMemberName
        self.mediaStorage = mediaStorage
        self.onTripFinished = onTripFinished
    }

    private var completedMissions: [RoomMission] {
        RecapMediaFilter.eligibleMissionsForRecap(from: missions)
    }

    private var skippedMissions: [RoomMission] {
        missions.filter(\.isSkipped)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // 1. 시네마틱 9:16 추억 리캡 플레이어 카드
                    recapStageSection
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(staggerSpring(index: 0), value: appeared)

                    // 2. 수집된 추억 사진 썸네일 스트립 + 사진 보관함 추가
                    thumbnailStripSection
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(staggerSpring(index: 1), value: appeared)

                    // 3. 트랜지션 & 배경 음악(BGM) 커스터마이저 카드
                    styleControlsCard
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(staggerSpring(index: 2), value: appeared)

                    // 오류 안내 & 재시도 배너
                    if let errorInfo {
                        FriendlyErrorBannerView(
                            errorInfo: errorInfo,
                            onRetry: {
                                self.errorInfo = nil
                                Task { await exportAndSaveMP4() }
                            },
                            onDismiss: {
                                withAnimation(uiPopSpring) {
                                    self.errorInfo = nil
                                }
                            }
                        )
                        .transition(.opacity)
                    }

                    // 4. AVFoundation MP4 내보내기 & 앨범 저장 CTA 카드
                    exportActionCard
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(staggerSpring(index: 3), value: appeared)
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("여행 추억 리캡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") {
                        audioPlayer.stop()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        haptics.playSelectionTick()
                        audioPlayer.isMuted.toggle()
                    } label: {
                        Image(systemName: audioPlayer.isMuted || !selectedMusic.hasAudio ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel(audioPlayer.isMuted ? "배경 음악 음소거 해제" : "배경 음악 음소거")
                }
            }
            .onChange(of: selectedPickerItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    await importPickedPhotos(newItems)
                }
            }
            .onChange(of: selectedMusic) { _, newTrack in
                if isPlaying && !slides.isEmpty {
                    audioPlayer.play(track: newTrack)
                } else {
                    audioPlayer.stop()
                }
            }
            .task {
                appeared = true
                await loadRecapSlides()
            }
            .task(id: playbackLoopKey) {
                await runPlaybackLoop()
            }
            .onDisappear {
                audioPlayer.stop()
            }
        }
    }

    private var playbackLoopKey: String {
        "\(isPlaying)-\(slides.count)-\(selectedTransition.rawValue)"
    }

    // MARK: - 1. 시네마틱 슬라이드쇼 스테이지

    private var recapStageSection: some View {
        VStack(spacing: 12) {
            if isLoadingSlides {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("미션 인증 추억 사진을 불러오고 있어요...")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 430)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous)
                )
            } else if let currentSlide = activeSlide {
                ZStack {
                    // Image-colored ambient halo behind hero photo card
                    if !reduceMotion {
                        Image(uiImage: currentSlide.image)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 430)
                            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                            .blur(radius: 30)
                            .opacity(0.32)
                            .offset(y: 16)
                            .scaleEffect(0.95)
                            .allowsHitTesting(false)
                    }

                    RecapHeroCanvas(
                        slide: currentSlide,
                        slideIndex: currentIndex,
                        totalSlides: slides.count,
                        slideProgress: slideProgress,
                        regionName: room.regionName,
                        transition: selectedTransition,
                        isPlaying: isPlaying,
                        onPrevious: stepPrevious,
                        onTogglePlay: togglePlayPause,
                        onNext: stepNext
                    )
                    .frame(height: 430)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 26, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
            } else {
                emptySlidesCard
            }
        }
    }

    private var emptySlidesCard: some View {
        ContentUnavailableView {
            Label(emptySlidesTitle, systemImage: "photo.stack.fill")
                .font(.headline.weight(.bold))
        } description: {
            Text(emptySlidesDescription)
                .font(.footnote)
        } actions: {
            HStack(spacing: 10) {
                PhotosPicker(
                    selection: $selectedPickerItems,
                    maxSelectionCount: 10,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Label("사진 보관함에서 추가", systemImage: "photo.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.tactileSelection)

                #if DEBUG
                if !completedMissions.isEmpty {
                    Button {
                        haptics.playRandomRoll()
                        Task { await generateSampleSeoulPostcards() }
                    } label: {
                        Label("완료 미션 샘플 엽서", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.tactileSelection)
                }
                #endif
            }
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .frame(minHeight: 280)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
    }

    private var emptySlidesTitle: String {
        if !skippedMissions.isEmpty && completedMissions.isEmpty {
            return "완료된 인증 사진이 0장이에요"
        }
        return "아직 모인 인증 사진이 없어요"
    }

    private var emptySlidesDescription: String {
        if !skippedMissions.isEmpty && completedMissions.isEmpty {
            return "건너뛴 장소 \(skippedMissions.count)곳은 리캡에서 자동으로 제외돼요.\n사진이 없어 리캡 영상을 생성할 수 없지만, 여행을 종료해 기록함에 안전하게 저장할 수 있어요."
        }
        if !skippedMissions.isEmpty {
            return "건너뛴 장소 \(skippedMissions.count)곳은 리캡에서 자동으로 제외돼요.\n완료된 미션의 사진을 추가하면 음악과 트랜지션이 담긴 추억 리캡 영상을 만들어 드려요."
        }
        return "현장 미션 인증을 통과하거나 보관함에서 여행 사진을 추가하면\n음악과 트랜지션이 담긴 추억 리캡 영상을 만들어 드려요."
    }

    // MARK: - 2. 썸네일 필름 스트립 + 사진 추가

    private var thumbnailStripSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Text("추억 사진 \(slides.count)장")
                        .font(.caption.weight(.bold).smallCaps())
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    if !skippedMissions.isEmpty {
                        Text("건너뛴 \(skippedMissions.count)곳 제외")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                }

                Spacer()

                if isImportingPhotos {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("사진 추가 중...")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    PhotosPicker(
                        selection: $selectedPickerItems,
                        maxSelectionCount: 10,
                        matching: .images,
                        photoLibrary: .shared()
                    ) {
                        Label("사진 추가", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)

            if !slides.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(slides.enumerated()), id: \.element.id) { index, item in
                            let isSelected = index == currentIndex
                            Button {
                                haptics.playSelectionTick()
                                withAnimation(uiPopSpring) {
                                    currentIndex = index
                                    slideProgress = 0
                                }
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    Image(uiImage: item.image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 68, height: 84)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                    Text("#\(index + 1)")
                                        .font(.caption2.weight(.bold))
                                        .fontDesign(.rounded)
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .padding(4)
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? Color.accentColor : Color.clear,
                                            lineWidth: 2.5
                                        )
                                }
                                .scaleEffect(isSelected ? 1.04 : 0.96)
                                .animation(uiPopSpring, value: isSelected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(index + 1)번째 사진 \(item.record.placeName)")
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    // MARK: - 3. 트랜지션 & BGM 선택 카드

    private var styleControlsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("화면 전환 트랜지션")
                    .font(.caption.weight(.bold).smallCaps())
                    .foregroundStyle(.secondary)

                HStack(spacing: 6) {
                    ForEach(RecapTransitionStyle.allCases) { style in
                        let isSelected = selectedTransition == style
                        Button {
                            haptics.playSelectionTick()
                            withAnimation(uiPopSpring) {
                                selectedTransition = style
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: style.iconName)
                                    .font(.caption2.weight(.semibold))
                                    .accessibilityHidden(true)
                                Text(style.title)
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(isSelected ? .white : .primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color.accentColor)
                                        .matchedGeometryEffect(id: "recapTransition", in: transitionNS)
                                } else {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color(.tertiarySystemGroupedBackground))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("배경 음악 (BGM)")
                    .font(.caption.weight(.bold).smallCaps())
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(RecapMusicTrack.allCases) { track in
                        let isSelected = selectedMusic == track
                        Button {
                            haptics.playSelectionTick()
                            withAnimation(uiPopSpring) {
                                selectedMusic = track
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: track.iconName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Text(track.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? Color.accentColor.opacity(0.12)
                                            : Color(.tertiarySystemGroupedBackground)
                                    )
                            }
                            .overlay {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 1.5)
                                        .matchedGeometryEffect(id: "recapMusic", in: musicNS)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "externaldrive.badge.icloud")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("사진 보관 위치: \(mediaStorage.providerName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    // MARK: - 4. AVFoundation MP4 내보내기 & 사진 앨범 저장 카드

    private var exportActionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "film.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("추억 리캡 MP4 영상 내보내기")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)

                    Text("1080×1920 세로 HD · 30fps · BGM 합성 · 사진 앨범 저장")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            if isExporting {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("추억 리캡 영상을 만들고 있어요...")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("\(Int((exportProgress * 100).rounded()))%")
                            .font(.caption.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: exportProgress * 100))
                            .foregroundStyle(Color.accentColor)
                    }

                    ProgressView(value: exportProgress, total: 1.0)
                        .tint(Color.accentColor)
                }
                .padding(12)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }

            if savedToPhotosSuccess, let exportedVideoURL {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.green)
                            .symbolEffect(.bounce, value: celebrationTrigger)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("사진 앨범에 MP4 저장 완료!")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.green)

                            Text(
                                archivedToJournal
                                    ? "내 여행 기록함에도 자동 저장되었어요. 언제든 다시 꺼내 볼 수 있어요."
                                    : "동행자와 바로 공유하거나 앨범에서 감상해 보세요."
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                    }

                    ShareLink(item: exportedVideoURL) {
                        Label("완성된 리캡 영상 공유하기", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                Color.accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                            )
                    }
                    .buttonStyle(.tactileSelection)

                    Button {
                        Task { await finishTripAndReturnHome() }
                    } label: {
                        HStack(spacing: 6) {
                            if isFinishingTrip {
                                ProgressView()
                                    .tint(.white)
                                    .controlSize(.small)
                            }
                            Label("여행 마무리하고 홈으로", systemImage: "checkmark.seal.fill")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            Color.green,
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                    }
                    .buttonStyle(.tactileSelection)
                    .disabled(isFinishingTrip)
                }
                .padding(12)
                .background(
                    Color.green.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }

            if slides.isEmpty && !isLoadingSlides {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "info.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text(
                        skippedMissions.isEmpty
                            ? "완료된 인증 사진이 0장이라 리캡 영상을 생성할 수 없어요. 사진을 추가하거나 아래 버튼으로 여행을 마무리해 주세요."
                            : "건너뛴 \(skippedMissions.count)곳을 제외하면 리캡에 담을 완료 사진이 0장이에요. 사진을 추가하거나 영상 저장 없이 여행을 마무리할 수 있어요."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }

            Button {
                Task { await exportAndSaveMP4() }
            } label: {
                HStack(spacing: 8) {
                    if isExporting {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                        Text("MP4 영상 생성 중...")
                            .font(.headline)
                    } else {
                        Image(systemName: "square.and.arrow.down.fill")
                            .font(.body.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(savedToPhotosSuccess ? "새로운 스타일로 다시 내보내기" : "MP4 영상 생성 및 앨범 저장")
                            .font(.headline)
                    }
                }
                .foregroundStyle((slides.isEmpty || isExporting) ? Color(.secondaryLabel) : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    slides.isEmpty || isExporting ? Color(.tertiarySystemFill) : Color.accentColor,
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)
            .disabled(slides.isEmpty || isExporting || isFinishingTrip)

            if !savedToPhotosSuccess {
                Button {
                    Task { await finishTripAndReturnHome() }
                } label: {
                    HStack(spacing: 6) {
                        if isFinishingTrip {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isFinishingTrip ? "여행 기록함에 저장 중..." : "영상 저장 없이 여행 종료하기")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .disabled(isExporting || isFinishingTrip)
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    // MARK: - Helpers & Actions

    private var activeSlide: RecapSlideItem? {
        guard slides.indices.contains(currentIndex) else { return slides.first }
        return slides[currentIndex]
    }

    private func loadRecapSlides() async {
        isLoadingSlides = true
        defer { isLoadingSlides = false }

        do {
            let rawRecords = try await mediaStorage.loadPhotoRecords(for: room.id)
            // 건너뛴(skipped) 미션에 속한 미디어는 자동 제외
            let eligibleRecords = RecapMediaFilter.eligiblePhotoRecords(from: rawRecords, missions: missions)
            var loaded: [RecapSlideItem] = []
            for record in eligibleRecords {
                if let data = try? await mediaStorage.loadPhotoData(for: record),
                   !data.isEmpty,
                   let image = UIImage(data: data) {
                    loaded.append(RecapSlideItem(record: record, image: image))
                }
            }

            // 완료된 인증 사진이 0장일 때는 리캡을 임의 생성하지 않고 안내 문구를 표시
            slides = loaded
            currentIndex = 0
            slideProgress = 0
            if !slides.isEmpty && isPlaying {
                audioPlayer.play(track: selectedMusic)
            } else {
                audioPlayer.stop()
            }
        } catch {
            errorInfo = AppErrorMapper.map(error, context: "추억 사진 불러오기")
        }
    }

    #if DEBUG
    private func buildSampleSlides(from targetMissions: [RoomMission]) -> [RecapSlideItem] {
        targetMissions.enumerated().map { idx, mission in
            let image = SampleRecapCardRenderer.renderPostcardImage(
                placeName: mission.placeName,
                regionName: room.regionName,
                category: mission.category,
                orderIndex: idx
            )
            let record = MissionPhotoRecord(
                id: UUID(),
                roomId: room.id,
                missionId: mission.id,
                dayNumber: mission.dayNumber,
                stopOrder: mission.stopOrder,
                placeId: mission.placeId,
                placeName: mission.placeName,
                category: mission.category,
                missionContent: mission.missionContent,
                aiComment: verificationComments[mission.id] ?? "\(mission.placeName)에서의 반짝이는 순간을 기록했어요!",
                capturedBy: mission.completedBy ?? currentMemberName,
                capturedAt: mission.completedAt ?? Date(),
                storageKey: "sample-\(mission.placeId).jpg",
                remoteURLString: nil
            )
            return RecapSlideItem(record: record, image: image)
        }
    }

    private func generateSampleSeoulPostcards() async {
        // 건너뛴(skipped) 미션을 제외하고 실제 완료(completed) 미션만으로 샘플 슬라이드 구성
        let seedMissions = Array(completedMissions.prefix(4))
        guard !seedMissions.isEmpty else { return }
        let generated = buildSampleSlides(from: seedMissions)
        withAnimation(uiPopSpring) {
            slides = generated
            currentIndex = 0
            slideProgress = 0
            isPlaying = true
        }
        audioPlayer.play(track: selectedMusic)
    }
    #endif

    private func importPickedPhotos(_ items: [PhotosPickerItem]) async {
        isImportingPhotos = true
        defer {
            isImportingPhotos = false
            selectedPickerItems = []
        }

        let candidateMissions: [RoomMission] = {
            if !completedMissions.isEmpty {
                return completedMissions
            }
            return missions.filter { !$0.isSkipped }
        }()

        var newlyAdded: [RecapSlideItem] = []
        for (idx, item) in items.enumerated() {
            do {
                guard let rawData = try await item.loadTransferable(type: Data.self) else { continue }
                let prepared = try await MissionImageProcessor.shared.prepareForUpload(
                    data: rawData,
                    maxPixelSize: 1280,
                    compressionQuality: 0.84
                )
                let fallbackMission = candidateMissions.isEmpty
                    ? nil
                    : candidateMissions[(slides.count + idx) % candidateMissions.count]
                let record = MissionPhotoRecord(
                    id: UUID(),
                    roomId: room.id,
                    missionId: fallbackMission?.id ?? UUID(),
                    dayNumber: fallbackMission?.dayNumber ?? 1,
                    stopOrder: fallbackMission?.stopOrder ?? (slides.count + idx + 1),
                    placeId: fallbackMission?.placeId ?? room.regionSlug,
                    placeName: fallbackMission?.placeName ?? room.regionName,
                    category: fallbackMission?.category ?? .attraction,
                    missionContent: fallbackMission?.missionContent ?? "직접 담아낸 서울 여행 스냅",
                    aiComment: fallbackMission.flatMap { verificationComments[$0.id] } ?? "직접 담아낸 소중한 서울 여행 스냅!",
                    capturedBy: currentMemberName,
                    capturedAt: Date(),
                    storageKey: "",
                    remoteURLString: nil
                )
                let saved = try await mediaStorage.saveMissionPhoto(jpegData: prepared.jpegData, metadata: record)
                newlyAdded.append(RecapSlideItem(record: saved, image: prepared.previewImage))
            } catch {
                errorInfo = AppErrorMapper.map(error, context: "사진 가져오기")
            }
        }

        if !newlyAdded.isEmpty {
            haptics.playSuccessConfirm()
            withAnimation(uiPopSpring) {
                // 샘플 카드만 있던 상태였다면 실제 사진으로 교체
                let hasOnlySamples = slides.allSatisfy { $0.record.storageKey.hasPrefix("sample-") }
                if hasOnlySamples {
                    slides = newlyAdded
                    currentIndex = 0
                } else {
                    slides.append(contentsOf: newlyAdded)
                }
                slideProgress = 0
            }
            if isPlaying {
                audioPlayer.play(track: selectedMusic)
            }
        }
    }

    private func runPlaybackLoop() async {
        guard isPlaying, !slides.isEmpty else { return }
        let tickSeconds = 0.05
        while !Task.isCancelled && isPlaying && !slides.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled && isPlaying else { break }
            let nextProgress = slideProgress + (tickSeconds / slideDurationSeconds)
            if nextProgress >= 1.0 {
                withAnimation(slideTransitionSpring) {
                    currentIndex = (currentIndex + 1) % max(1, slides.count)
                    slideProgress = 0
                }
            } else {
                slideProgress = nextProgress
            }
        }
    }

    private func togglePlayPause() {
        haptics.playSelectionTick()
        withAnimation(uiPopSpring) {
            isPlaying.toggle()
        }
        if isPlaying {
            audioPlayer.resume(track: selectedMusic)
        } else {
            audioPlayer.pause()
        }
    }

    private func stepPrevious() {
        guard !slides.isEmpty else { return }
        haptics.playSelectionTick()
        withAnimation(slideTransitionSpring) {
            currentIndex = (currentIndex - 1 + slides.count) % slides.count
            slideProgress = 0
        }
    }

    private func stepNext() {
        guard !slides.isEmpty else { return }
        haptics.playSelectionTick()
        withAnimation(slideTransitionSpring) {
            currentIndex = (currentIndex + 1) % slides.count
            slideProgress = 0
        }
    }

    private func exportAndSaveMP4() async {
        let validSlides = RecapMediaFilter.eligibleSlides(from: slides, missions: missions)
        guard !validSlides.isEmpty, !isExporting else { return }
        isExporting = true
        exportProgress = 0
        errorInfo = nil
        savedToPhotosSuccess = false
        defer { isExporting = false }

        do {
            let exportInputs: [RecapVideoExporter.ExportSlideInput] = validSlides.compactMap { slide in
                guard let jpeg = slide.image.jpegData(compressionQuality: 0.88), !jpeg.isEmpty else { return nil }
                return RecapVideoExporter.ExportSlideInput(
                    placeName: slide.record.placeName,
                    regionName: room.regionName,
                    dayNumber: slide.record.dayNumber,
                    stopOrder: slide.record.stopOrder,
                    aiComment: slide.record.aiComment,
                    capturedBy: slide.record.capturedBy,
                    jpegData: jpeg
                )
            }
            guard !exportInputs.isEmpty else {
                throw RecapExportError.emptySlides
            }

            let videoURL = try await RecapVideoExporter.shared.exportRecapMP4(
                slides: exportInputs,
                regionTitle: room.regionName,
                transition: selectedTransition,
                musicTrack: selectedMusic,
                onProgress: { ratio in
                    Task { @MainActor in
                        self.exportProgress = ratio
                    }
                }
            )

            // 스토리지 추상화 레이어에도 아카이브 저장 (향후 Cloudflare R2 업로드 자동 연동)
            let archivedURL = (try? await mediaStorage.uploadRecapVideo(localFileURL: videoURL, roomId: room.id)) ?? videoURL
            exportedVideoURL = archivedURL

            // SwiftData '내 여행 기록함'에 자동 아카이브 (MP4 경로·코스·사진 경로·동행자 저장)
            if (try? await archiveCurrentTrip(recapVideoURL: archivedURL)) != nil {
                archivedToJournal = true
            }

            // iOS 사진 앨범에 저장
            try await RecapVideoExporter.shared.saveVideoToPhotoLibrary(fileURL: videoURL)

            // 리캡 완료 시 진행 중인 여행 방 상태 자동 초기화
            ActiveRoomStore.shared.clear()

            withAnimation(uiPopSpring) {
                savedToPhotosSuccess = true
                celebrationTrigger += 1
            }
            haptics.playMissionCelebration()
        } catch {
            errorInfo = AppErrorMapper.map(error, context: "추억 리캡 영상 내보내기")
            haptics.playErrorShake()
        }
    }

    private func finishTripAndReturnHome() async {
        guard !isFinishingTrip else { return }
        isFinishingTrip = true
        defer { isFinishingTrip = false }

        // 아직 기록함에 저장되지 않았거나 최신 리캡 상태를 반영하기 위해 자동 아카이브(Upsert)
        _ = try? await archiveCurrentTrip(recapVideoURL: exportedVideoURL)
        archivedToJournal = true

        haptics.playSuccessConfirm()
        audioPlayer.stop()
        ActiveRoomStore.shared.clear()
        dismiss()
        onTripFinished?()
    }

    @discardableResult
    private func archiveCurrentTrip(recapVideoURL: URL?) async throws -> ArchivedTrip {
        let resolvedMembers: [RoomMember]
        if !members.isEmpty {
            resolvedMembers = members
        } else {
            resolvedMembers = [
                RoomMember(
                    id: UUID(),
                    roomId: room.id,
                    nickname: currentMemberName,
                    isHost: true,
                    joinedAt: room.createdAt
                )
            ]
        }

        return try await TripArchiveService.archiveCompletedTrip(
            room: room,
            members: resolvedMembers,
            missions: missions,
            slides: RecapMediaFilter.eligibleSlides(from: slides, missions: missions),
            verificationComments: verificationComments,
            verificationModes: verificationModes,
            recapVideoURL: recapVideoURL,
            transition: recapVideoURL != nil ? selectedTransition : nil,
            musicTrack: recapVideoURL != nil ? selectedMusic : nil,
            mediaStorage: mediaStorage,
            modelContext: modelContext
        )
    }

    // MARK: - Springs

    private var uiPopSpring: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.65)
    }

    private var slideTransitionSpring: Animation {
        reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.45, dampingFraction: 0.80)
    }

    private func staggerSpring(index: Int) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.48, dampingFraction: 0.80).delay(Double(index) * 0.06)
    }
}

// MARK: - 히어로 슬라이드쇼 캔버스 서브뷰

private struct RecapHeroCanvas: View {
    let slide: RecapSlideItem
    let slideIndex: Int
    let totalSlides: Int
    let slideProgress: Double
    let regionName: String
    let transition: RecapTransitionStyle
    let isPlaying: Bool
    let onPrevious: () -> Void
    let onTogglePlay: () -> Void
    let onNext: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color(white: 0.06)

            Image(uiImage: slide.image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(kenBurnsScale)
                .offset(x: kenBurnsOffsetX)
                .id(slide.id)
                .transition(activeTransition)
                .clipped()

            // Diagonal glass gloss overlay
            LinearGradient(
                colors: [.white.opacity(0.16), .clear],
                startPoint: .topLeading,
                endPoint: .center
            )
            .blendMode(.softLight)
            .allowsHitTesting(false)

            // 상/하단 가독성 비네팅
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.58), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 92)

                Spacer()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.80)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 190)
            }
            .allowsHitTesting(false)

            // UI 오버레이
            VStack(alignment: .leading, spacing: 0) {
                // 상단 스토리 세그먼트 바
                HStack(spacing: 5) {
                    ForEach(0..<max(1, totalSlides), id: \.self) { idx in
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.28))
                                Capsule()
                                    .fill(.white)
                                    .frame(width: geo.size.width * segmentRatio(for: idx))
                            }
                        }
                        .frame(height: 3.5)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)

                HStack {
                    Text("GALLAE · \(regionName)")
                        .font(.caption2.weight(.bold))
                        .fontDesign(.monospaced)
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.86))

                    Spacer()

                    Text("\(slideIndex + 1)/\(totalSlides)")
                        .font(.caption2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.45), in: Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.top, 9)

                Spacer()

                // 하단 에디토리얼 캡션 + 컨트롤
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("DAY \(slide.record.dayNumber) · #\(slide.record.stopOrder)")
                            .font(.caption2.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(Color(red: 0.55, green: 0.95, blue: 0.75))

                        Text("· \(slide.record.capturedBy)님 촬영")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.78))
                    }

                    Text(slide.record.placeName)
                        .font(.title2.weight(.bold))
                        .fontDesign(.serif)
                        .foregroundStyle(.white)

                    if let comment = slide.record.aiComment, !comment.isEmpty {
                        Text("“\(comment)”")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.white.opacity(0.90))
                            .lineLimit(2)
                    }

                    HStack(spacing: 12) {
                        Button(action: onPrevious) {
                            Image(systemName: "backward.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.white.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("이전 추억 사진")

                        Button(action: onTogglePlay) {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 40, height: 40)
                                .background(.white, in: Circle())
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel(isPlaying ? "슬라이드쇼 일시정지" : "슬라이드쇼 재생")

                        Button(action: onNext) {
                            Image(systemName: "forward.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(.white.opacity(0.18), in: Circle())
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("다음 추억 사진")

                        Spacer()
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
        }
    }

    private var kenBurnsScale: CGFloat {
        guard !reduceMotion else { return 1.0 }
        switch transition {
        case .kenBurns:
            return 1.0 + CGFloat(slideProgress) * 0.09
        case .crossDissolve:
            return 1.0 + CGFloat(slideProgress) * 0.03
        case .filmSlide:
            return 1.0
        }
    }

    private var kenBurnsOffsetX: CGFloat {
        guard !reduceMotion, transition == .kenBurns else { return 0 }
        let direction: CGFloat = slideIndex % 2 == 0 ? 1 : -1
        return direction * CGFloat(slideProgress - 0.5) * 16
    }

    private var activeTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        switch transition {
        case .crossDissolve:
            return .opacity
        case .kenBurns:
            return .scale(scale: 1.04).combined(with: .opacity)
        case .filmSlide:
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        }
    }

    private func segmentRatio(for index: Int) -> CGFloat {
        if index < slideIndex { return 1.0 }
        if index == slideIndex { return CGFloat(min(1.0, max(0.0, slideProgress))) }
        return 0.0
    }
}

// MARK: - Preview

#Preview("여행 추억 리캡 슬라이드쇼") {
    let sample = PreviewRoomService.sampleSession()
    TripRecapSlideshowView(
        room: sample.room,
        members: sample.members,
        missions: sample.missions,
        verificationComments: [:],
        currentMemberName: sample.currentMember.nickname,
        mediaStorage: LocalMissionMediaStorage.shared
    )
    .modelContainer(for: [ArchivedTrip.self, ArchivedMissionRecord.self], inMemory: true)
}

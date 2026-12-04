import SwiftData
import SwiftUI

// MARK: - Main View: 여행 일기장 상세 화면 (코스 타임라인 · 인증 사진 그리드 · 리캡 영상 재생/공유)

struct TripArchiveDetailView: View {
    let trip: ArchivedTrip

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedDayFilter: Int? = nil // nil = 전체 일차
    @State private var selectedPhotoRecord: ArchivedMissionRecord?
    @State private var videoPlaybackRequest: RecapVideoPlaybackRequest?
    @State private var showDeleteConfirm = false
    @State private var isGeneratingVideo = false
    @State private var videoGenerationProgress: Double = 0
    @State private var videoErrorMessage: String?
    @State private var appeared = false

    @Namespace private var dayFilterNS
    private let haptics = HapticsManager.shared

    private var filteredTimelineRecords: [ArchivedMissionRecord] {
        let sorted = trip.sortedMissionRecords
        guard let selectedDayFilter else { return sorted }
        return sorted.filter { $0.dayNumber == selectedDayFilter }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                // 1. 에디토리얼 일기장 히어로 커버 + 동행자 · 핵심 지표
                journalHeroSection
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                    .animation(staggerAnimation(index: 0), value: appeared)

                // 2. 저장된 리캡 영상 다시 보기 / 공유 카드
                recapVideoSection
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                    .animation(staggerAnimation(index: 1), value: appeared)

                // 3. 인증 사진 그리드
                photoGridSection
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                    .animation(staggerAnimation(index: 2), value: appeared)

                // 4. 코스 타임라인
                courseTimelineSection
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                    .animation(staggerAnimation(index: 3), value: appeared)
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 40)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("여행 일기")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let videoURL = trip.resolvedRecapVideoURL {
                    ShareLink(item: videoURL) {
                        Label("리캡 영상 공유", systemImage: "square.and.arrow.up")
                    }
                }

                Menu {
                    Button(role: .destructive) {
                        haptics.playSelectionTick()
                        showDeleteConfirm = true
                    } label: {
                        Label("이 여행 기록 삭제", systemImage: "trash")
                    }
                } label: {
                    Label("더보기", systemImage: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog(
            "이 여행 기록을 삭제할까요?",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("기록 삭제", role: .destructive) {
                haptics.playSelectionTick()
                Task {
                    await TripArchiveService.deleteTrip(trip, in: modelContext)
                    dismiss()
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("'\(trip.title)' 여행의 코스 기록과 기기에 저장된 추억 사진·리캡 영상이 함께 삭제됩니다.")
        }
        .alert(
            "리캡 영상 생성 오류",
            isPresented: Binding(
                get: { videoErrorMessage != nil },
                set: { if !$0 { videoErrorMessage = nil } }
            )
        ) {
            Button("확인", role: .cancel) {
                videoErrorMessage = nil
            }
        } message: {
            Text(videoErrorMessage ?? "")
        }
        .sheet(item: $selectedPhotoRecord) { record in
            ArchivedPhotoLightboxSheet(
                record: record,
                regionName: trip.regionName
            )
        }
        .sheet(item: $videoPlaybackRequest) { request in
            RecapVideoPlayerSheet(request: request)
        }
        .onAppear {
            appeared = true
        }
    }

    // MARK: - 1. 히어로 커버 + 동행자 및 지표 스트립

    private var journalHeroSection: some View {
        VStack(spacing: 14) {
            ZStack {
                // Image-colored ambient halo behind hero cover
                if !reduceMotion, trip.primaryCoverPhotoPath != nil || trip.primaryCoverRemoteURL != nil {
                    ArchivedPhotoThumbnailView(
                        relativePath: trip.primaryCoverPhotoPath,
                        remoteURLString: trip.primaryCoverRemoteURL,
                        targetSize: CGSize(width: 240, height: 180),
                        cornerRadius: 26,
                        showGloss: false
                    )
                    .frame(height: 248)
                    .blur(radius: 28)
                    .opacity(0.28)
                    .offset(y: 14)
                    .scaleEffect(0.95)
                    .allowsHitTesting(false)
                }

                ZStack(alignment: .bottomLeading) {
                    ArchivedPhotoThumbnailView(
                        relativePath: trip.primaryCoverPhotoPath,
                        remoteURLString: trip.primaryCoverRemoteURL,
                        targetSize: CGSize(width: 680, height: 420),
                        cornerRadius: 26,
                        showGloss: true,
                        fallbackIcon: "map.fill",
                        fallbackTint: .accentColor
                    )
                    .frame(height: 248)

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.28), .black.opacity(0.84)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(trip.regionName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.white.opacity(0.20), in: Capsule())

                            Text(trip.formattedDate)
                                .font(.caption.weight(.semibold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.86))

                            Spacer()

                            Text("\(trip.completionPercentage)%")
                                .font(.caption.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(trip.completionPercentage == 100 ? Color(red: 0.55, green: 0.95, blue: 0.75) : .white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.45), in: Capsule())
                        }

                        Text(trip.title)
                            .font(.title2.weight(.bold))
                            .fontDesign(.serif)
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)

                        if !trip.conditionSummary.isEmpty {
                            Text(trip.conditionSummary)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.82))
                        }
                    }
                    .padding(18)
                }
                .frame(height: 248)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }

            // 동행자 & 여행 지표 카드
            VStack(alignment: .leading, spacing: 14) {
                if !trip.companionNames.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("함께한 동행자")
                            .font(.caption.weight(.bold).smallCaps())
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal) {
                            HStack(spacing: 8) {
                                ForEach(Array(trip.companionNames.enumerated()), id: \.element) { index, name in
                                    HStack(spacing: 6) {
                                        Text(name.first.map(String.init) ?? "?")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 22, height: 22)
                                            .background(
                                                index == 0 ? Color.accentColor : Color.secondary.opacity(0.75),
                                                in: Circle()
                                            )

                                        Text(name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                                    .padding(.leading, 4)
                                    .padding(.trailing, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        Color(uiColor: .tertiarySystemGroupedBackground),
                                        in: Capsule()
                                    )
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                    }
                }

                HStack(spacing: 10) {
                    DetailMetricWell(
                        label: "총 이동 거리",
                        value: trip.formattedDistance,
                        icon: "point.topleft.down.curvedto.point.bottomright.up",
                        tint: .accentColor
                    )

                    DetailMetricWell(
                        label: "미션 달성",
                        value: "\(trip.completedMissionCount)/\(trip.totalMissionCount)",
                        icon: "checkmark.seal.fill",
                        tint: .green
                    )

                    DetailMetricWell(
                        label: "인증 사진",
                        value: "\(trip.photoMissionRecords.count)장",
                        icon: "camera.fill",
                        tint: .orange
                    )
                }

                if trip.skippedMissionCount > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "forward.end.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Text("건너뛴 장소 \(trip.skippedMissionCount)곳 포함 · 리캡 및 사진 그리드에서는 자동 제외되었어요.")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color(uiColor: .tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                }
            }
            .padding(16)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
        }
    }

    // MARK: - 2. 저장된 리캡 영상 다시 보기 & 공유 카드

    private var recapVideoSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("추억 리캡 영상")
                    .font(.caption.weight(.bold).smallCaps())
                    .foregroundStyle(.secondary)

                Spacer()

                if let transition = trip.recapTransition {
                    Text(transition.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 4)

            if let videoURL = trip.resolvedRecapVideoURL {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        Button {
                            openVideoPlayer(url: videoURL)
                        } label: {
                            ZStack {
                                ArchivedPhotoThumbnailView(
                                    relativePath: trip.primaryCoverPhotoPath,
                                    remoteURLString: trip.primaryCoverRemoteURL,
                                    targetSize: CGSize(width: 96, height: 120),
                                    cornerRadius: 14,
                                    showGloss: true
                                )
                                .frame(width: 72, height: 92)

                                Circle()
                                    .fill(.black.opacity(0.55))
                                    .frame(width: 34, height: 34)
                                    .overlay {
                                        Image(systemName: "play.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .offset(x: 1)
                                    }
                            }
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("저장된 리캡 영상 재생")

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                Image(systemName: "film.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                                    .accessibilityHidden(true)

                                Text("리캡 MP4 보관됨")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                            }

                            Text(videoSubtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Button {
                            openVideoPlayer(url: videoURL)
                        } label: {
                            Label("다시 보기", systemImage: "play.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    Color.accentColor,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                )
                        }
                        .buttonStyle(.tactileSelection)

                        ShareLink(item: videoURL) {
                            Label("공유", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                                .background(
                                    Color.accentColor.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                )
                        }
                        .buttonStyle(.tactileSelection)
                    }
                }
                .padding(16)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "film.stack")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("저장된 리캡 영상이 아직 없어요")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)

                            Text(
                                trip.photoMissionRecords.isEmpty
                                    ? (trip.skippedMissionCount > 0
                                        ? "건너뛴 장소 \(trip.skippedMissionCount)곳을 제외하면 완료된 인증 사진이 없어 리캡 영상을 만들 수 없어요."
                                        : "인증 사진이 저장된 여행에서 리캡 영상을 만들 수 있어요.")
                                    : "저장된 인증 사진 \(trip.photoMissionRecords.count)장으로 지금 바로 리캡 MP4를 만들어 보관할 수 있어요."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }

                    if isGeneratingVideo {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("리캡 MP4 합성 중...")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                Text("\(Int((videoGenerationProgress * 100).rounded()))%")
                                    .font(.caption.weight(.bold))
                                    .fontDesign(.rounded)
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: videoGenerationProgress * 100))
                                    .foregroundStyle(Color.accentColor)
                            }
                            ProgressView(value: videoGenerationProgress, total: 1.0)
                                .tint(Color.accentColor)
                        }
                        .padding(10)
                        .background(
                            Color(uiColor: .tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    } else if !trip.photoMissionRecords.isEmpty {
                        Button {
                            Task { await generateMissingRecapVideo() }
                        } label: {
                            Label("저장된 사진으로 리캡 MP4 만들기", systemImage: "sparkles.tv.fill")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    Color.accentColor.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                                )
                        }
                        .buttonStyle(.tactileSelection)
                    }
                }
                .padding(16)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
            }
        }
    }

    private var videoSubtitle: String {
        var parts: [String] = ["세로 HD MP4"]
        if let music = trip.recapMusic, music.hasAudio {
            parts.append("BGM · \(music.title)")
        }
        parts.append("언제든 재생 및 공유 가능")
        return parts.joined(separator: " · ")
    }

    // MARK: - 3. 인증 사진 그리드 섹션

    private var photoGridSection: some View {
        let photos = trip.photoMissionRecords
        let columns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("인증 사진 그리드")
                    .font(.caption.weight(.bold).smallCaps())
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(photos.count)장")
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            if photos.isEmpty {
                ContentUnavailableView {
                    Label("저장된 인증 사진이 없어요", systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline.weight(.bold))
                } description: {
                    Text("현장 사진 미션을 인증하고 여행을 마무리하면 이곳에 추억 사진이 보관돼요.")
                        .font(.caption)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
            } else {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(photos, id: \.id) { record in
                        Button {
                            haptics.playSelectionTick()
                            selectedPhotoRecord = record
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                ArchivedPhotoThumbnailView(
                                    relativePath: record.photoRelativePath,
                                    remoteURLString: record.photoRemoteURLString,
                                    targetSize: CGSize(width: 180, height: 220),
                                    cornerRadius: 14,
                                    showGloss: true
                                )
                                .aspectRatio(0.82, contentMode: .fill)

                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.68)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .allowsHitTesting(false)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text("#\(record.stopOrder)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(Color(red: 0.55, green: 0.95, blue: 0.75))

                                    Text(record.placeName)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                .padding(7)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("\(record.placeName) 인증 사진 크게 보기")
                    }
                }
            }
        }
    }

    // MARK: - 4. 코스 타임라인 섹션

    private var courseTimelineSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("코스 타임라인")
                    .font(.caption.weight(.bold).smallCaps())
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(filteredTimelineRecords.count)개 스팟")
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            if trip.availableDayNumbers.count > 1 {
                dayFilterStrip
            }

            VStack(spacing: 0) {
                let items = filteredTimelineRecords
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("표시할 코스 기록이 없어요", systemImage: "map")
                            .font(.subheadline.weight(.bold))
                    } description: {
                        Text(selectedDayFilter == nil
                            ? "이 여행에 저장된 스팟 타임라인이 비어 있어요."
                            : "선택한 일차에 기록된 스팟이 없어요.")
                            .font(.caption)
                    } actions: {
                        if selectedDayFilter != nil {
                            Button {
                                haptics.playSelectionTick()
                                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.72)) {
                                    selectedDayFilter = nil
                                }
                            } label: {
                                Label("전체 일차 보기", systemImage: "list.bullet")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(Color.accentColor, in: Capsule())
                            }
                            .buttonStyle(.tactileSelection)
                        }
                    }
                    .padding(.vertical, 12)
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, record in
                        ArchivedTimelineStopRow(
                            record: record,
                            isLast: index == items.count - 1,
                            onTapPhoto: record.hasPhoto ? {
                                haptics.playSelectionTick()
                                selectedPhotoRecord = record
                            } : nil
                        )
                    }
                }
            }
            .padding(16)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
        }
    }

    private var dayFilterStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                dayFilterChip(title: "전체 일차", day: nil)
                ForEach(trip.availableDayNumbers, id: \.self) { day in
                    dayFilterChip(title: "\(day)일차", day: day)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func dayFilterChip(title: String, day: Int?) -> some View {
        let isSelected = selectedDayFilter == day
        return Button {
            haptics.playSelectionTick()
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.72)) {
                selectedDayFilter = day
            }
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.accentColor)
                            .matchedGeometryEffect(id: "archiveDayFilter", in: dayFilterNS)
                    } else {
                        Capsule()
                            .fill(Color(uiColor: .secondarySystemGroupedBackground))
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func openVideoPlayer(url: URL) {
        haptics.playSelectionTick()
        videoPlaybackRequest = RecapVideoPlaybackRequest(
            videoURL: url,
            tripTitle: trip.title,
            regionName: trip.regionName,
            dateText: trip.formattedDate,
            transitionTitle: trip.recapTransition?.title,
            musicTitle: trip.recapMusic?.title
        )
    }

    private func generateMissingRecapVideo() async {
        guard !isGeneratingVideo else { return }
        isGeneratingVideo = true
        videoGenerationProgress = 0
        defer { isGeneratingVideo = false }

        do {
            let url = try await TripArchiveService.generateAndAttachRecapVideo(
                for: trip,
                modelContext: modelContext,
                onProgress: { ratio in
                    Task { @MainActor in
                        videoGenerationProgress = ratio
                    }
                }
            )
            haptics.playSuccessConfirm()
            openVideoPlayer(url: url)
        } catch {
            videoErrorMessage = error.localizedDescription
            haptics.playErrorShake()
        }
    }

    private func staggerAnimation(index: Int) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.46, dampingFraction: 0.80).delay(Double(index) * 0.055)
    }
}

// MARK: - 상세 상단 지표 셀

private struct DetailMetricWell: View {
    let label: String
    let value: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(value)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }
}

// MARK: - 타임라인 스팟 행

private struct ArchivedTimelineStopRow: View {
    let record: ArchivedMissionRecord
    let isLast: Bool
    let onTapPhoto: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // 좌측 수직 레일 + 번호/체크/건너뜀 배지
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(railCircleFillColor)
                        .frame(width: 26, height: 26)

                    if record.isCompleted {
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                    } else if record.isSkipped {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(record.stopOrder)")
                            .font(.caption2.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                if !isLast {
                    Rectangle()
                        .fill(Color(uiColor: .separator).opacity(0.45))
                        .frame(width: 2)
                        .frame(minHeight: 44, maxHeight: .infinity)
                        .padding(.vertical, 4)
                }
            }
            .frame(width: 26)

            // 우측 스팟 내용
            VStack(alignment: .leading, spacing: 7) {
                // 이전 스팟에서의 이동 정보 (첫 스팟 제외)
                if record.travelMinutesFromPrevious > 0, record.travelMode != .none {
                    HStack(spacing: 4) {
                        Image(systemName: record.travelMode.iconName)
                            .font(.system(size: 10, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("\(record.travelMode.label) \(record.travelMinutesFromPrevious)분 이동")
                            .font(.caption2.weight(.semibold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Color(uiColor: .tertiarySystemGroupedBackground),
                        in: Capsule()
                    )
                }

                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("DAY \(record.dayNumber)")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(Color.accentColor)

                            Text(record.category.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(record.isSkipped ? .secondary : record.category.tintColor)

                            if record.isSkipped {
                                Text("건너뜀")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color(uiColor: .systemGray5), in: Capsule())
                            }

                            if !record.formattedTimeRange.isEmpty {
                                Text("· \(record.formattedTimeRange)")
                                    .font(.caption2.weight(.medium))
                                    .fontDesign(.rounded)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Text(record.placeName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(record.isSkipped ? .secondary : .primary)

                        Text(record.missionContent)
                            .font(.footnote)
                            .foregroundStyle(record.isSkipped ? .tertiary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 4)

                    if !record.isSkipped, let onTapPhoto {
                        Button(action: onTapPhoto) {
                            ArchivedPhotoThumbnailView(
                                relativePath: record.photoRelativePath,
                                remoteURLString: record.photoRemoteURLString,
                                targetSize: CGSize(width: 64, height: 64),
                                cornerRadius: 11,
                                showGloss: true
                            )
                            .frame(width: 54, height: 54)
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("\(record.placeName) 인증 사진 보기")
                    }
                }

                // 완료자 · 건너뜀 기록 및 AI 코멘트
                if record.isCompleted {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                                .accessibilityHidden(true)

                            Text(completedByLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)

                            if record.isPhotoOnlyVerified {
                                Text("사진 단독 인증")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.indigo)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.indigo.opacity(0.12), in: Capsule())
                            }

                            if let time = record.formattedCompletedTime {
                                Text("· \(time)")
                                    .font(.caption2.weight(.medium))
                                    .fontDesign(.monospaced)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let comment = record.aiComment, !comment.isEmpty {
                            Text("“\(comment)”")
                                .font(.caption)
                                .foregroundStyle(.primary.opacity(0.88))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    Color(uiColor: .tertiarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                                )
                        }
                    }
                    .padding(.top, 2)
                } else if record.isSkipped {
                    HStack(spacing: 5) {
                        Image(systemName: "forward.end.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Text(skippedByLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)

                        if let reason = record.skipReason, !reason.isEmpty {
                            Text("· \(reason)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        if let time = record.formattedSkippedTime {
                            Text("· \(time)")
                                .font(.caption2.weight(.medium))
                                .fontDesign(.monospaced)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color(uiColor: .tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .padding(.top, 2)
                }
            }
            .padding(.bottom, isLast ? 0 : 18)
        }
    }

    private var railCircleFillColor: Color {
        if record.isCompleted {
            return .green
        }
        if record.isSkipped {
            return Color(uiColor: .systemGray5)
        }
        return Color(uiColor: .tertiarySystemFill)
    }

    private var completedByLabel: String {
        if let actor = record.completedBy, !actor.isEmpty {
            return "\(actor)님 미션 완료"
        }
        return "미션 완료"
    }

    private var skippedByLabel: String {
        if let actor = record.skippedBy, !actor.isEmpty {
            return "\(actor)님 건너뜀"
        }
        return "건너뛴 장소"
    }
}

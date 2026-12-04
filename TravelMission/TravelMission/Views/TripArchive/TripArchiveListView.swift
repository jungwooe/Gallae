import SwiftData
import SwiftUI

// MARK: - Main View: SwiftData 기반 '내 여행 기록함' 목록 화면

struct TripArchiveListView: View {
    let onStartNewTrip: (() -> Void)?

    @Query(sort: \ArchivedTrip.completedAt, order: .reverse)
    private var trips: [ArchivedTrip]

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedTripID: UUID?
    @State private var appeared = false
    @State private var deleteFeedbackCount = 0

    #if DEBUG
    @State private var isCreatingSample = false
    @State private var sampleCreatedCount = 0
    @State private var sampleErrorMessage: String?
    #endif

    private let haptics = HapticsManager.shared

    init(onStartNewTrip: (() -> Void)? = nil) {
        self.onStartNewTrip = onStartNewTrip
    }

    private var totalCompletedMissions: Int {
        trips.reduce(0) { $0 + $1.completedMissionCount }
    }

    private var totalSavedPhotos: Int {
        trips.reduce(0) { $0 + $1.photoMissionRecords.count }
    }

    var body: some View {
        Group {
            if trips.isEmpty {
                emptyArchiveScrollView
            } else {
                populatedArchiveList
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("내 여행 기록함")
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(item: $selectedTripID) { tripID in
            if let trip = trips.first(where: { $0.id == tripID }) {
                TripArchiveDetailView(trip: trip)
            } else {
                ContentUnavailableView(
                    "여행 기록을 찾을 수 없어요",
                    systemImage: "book.closed",
                    description: Text("삭제되었거나 더 이상 존재하지 않는 여행 기록입니다.")
                )
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: deleteFeedbackCount)
        #if DEBUG
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await createDebugSampleTrip() }
                } label: {
                    if isCreatingSample {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("샘플 생성", systemImage: "plus.rectangle.on.folder.fill")
                    }
                }
                .disabled(isCreatingSample)
                .accessibilityLabel("샘플 완료 여행 1건 생성")
            }
        }
        .alert(
            "샘플 여행 생성 오류",
            isPresented: Binding(
                get: { sampleErrorMessage != nil },
                set: { if !$0 { sampleErrorMessage = nil } }
            )
        ) {
            Button("확인", role: .cancel) {
                sampleErrorMessage = nil
            }
        } message: {
            Text(sampleErrorMessage ?? "")
        }
        #endif
        .onAppear {
            appeared = true
        }
    }

    // MARK: - 저장된 여행이 있을 때의 목록 (Swipe to Delete 지원)

    private var populatedArchiveList: some View {
        List {
            #if DEBUG
            DebugSampleGeneratorBanner(
                isCreating: isCreatingSample,
                createdCount: sampleCreatedCount,
                onGenerate: {
                    Task { await createDebugSampleTrip() }
                }
            )
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            #endif

            ArchiveJournalSummaryHeader(
                tripCount: trips.count,
                completedMissionCount: totalCompletedMissions,
                photoCount: totalSavedPhotos
            )
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 10, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            ForEach(Array(trips.enumerated()), id: \.element.id) { index, trip in
                TripArchiveCardRow(trip: trip) {
                    haptics.playSelectionTick()
                    selectedTripID = trip.id
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 12)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.14)
                        : .spring(response: 0.45, dampingFraction: 0.80)
                            .delay(min(Double(index) * 0.055, 0.30)),
                    value: appeared
                )
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        deleteTrip(trip)
                    } label: {
                        Label("삭제", systemImage: "trash.fill")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
    }

    // MARK: - 저장된 여행이 없을 때의 빈 상태(Empty State)

    private var emptyArchiveScrollView: some View {
        ScrollView {
            VStack(spacing: 20) {
                #if DEBUG
                DebugSampleGeneratorBanner(
                    isCreating: isCreatingSample,
                    createdCount: sampleCreatedCount,
                    onGenerate: {
                        Task { await createDebugSampleTrip() }
                    }
                )
                #endif

                ContentUnavailableView {
                    Label {
                        Text("아직 기록된 여행이 없어요")
                            .font(.title3.weight(.bold))
                            .fontDesign(.serif)
                    } icon: {
                        Image(systemName: "book.pages.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor)
                    }
                } description: {
                    Text("서울 미션 여행을 마치거나 추억 리캡 영상을 만들면\n코스·인증 사진·동행자 기록이 일기장처럼 차곡차곡 쌓여요.")
                        .font(.subheadline)
                        .lineSpacing(3)
                } actions: {
                    if let onStartNewTrip {
                        Button {
                            haptics.playSelectionTick()
                            onStartNewTrip()
                        } label: {
                            Label("새 서울 여행 떠나기", systemImage: "map.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 13)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .buttonStyle(.tactileSelection)
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
        }
    }

    // MARK: - Actions

    private func deleteTrip(_ trip: ArchivedTrip) {
        deleteFeedbackCount += 1
        haptics.playSelectionTick()
        if selectedTripID == trip.id {
            selectedTripID = nil
        }
        Task {
            withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.38, dampingFraction: 0.78)) {
                // SwiftData 삭제는 비동기 미디어 정리와 함께 수행
            }
            await TripArchiveService.deleteTrip(trip, in: modelContext)
        }
    }

    #if DEBUG
    private func createDebugSampleTrip() async {
        guard !isCreatingSample else { return }
        isCreatingSample = true
        defer { isCreatingSample = false }

        do {
            _ = try await TripArchiveSampleFactory.createSampleArchivedTrip(
                in: modelContext,
                existingCount: trips.count
            )
            withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.72)) {
                sampleCreatedCount += 1
            }
            haptics.playSuccessConfirm()
        } catch {
            sampleErrorMessage = error.localizedDescription
            haptics.playErrorShake()
        }
    }
    #endif
}

// MARK: - 상단 여행 기록 요약 카드

private struct ArchiveJournalSummaryHeader: View {
    let tripCount: Int
    let completedMissionCount: Int
    let photoCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SEOUL TRAVEL JOURNAL")
                        .font(.caption2.weight(.bold).smallCaps())
                        .fontDesign(.monospaced)
                        .foregroundStyle(Color.accentColor)

                    Text("함께 걸었던 서울의 페이지들")
                        .font(.headline.weight(.bold))
                        .fontDesign(.serif)
                        .foregroundStyle(.primary)
                }

                Spacer()

                Image(systemName: "bookmark.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color.accentColor.opacity(0.75))
                    .accessibilityHidden(true)
            }

            HStack(spacing: 10) {
                SummaryStatWell(
                    title: "저장된 여행",
                    value: tripCount,
                    unit: "건",
                    icon: "suitcase.fill",
                    tint: .accentColor
                )

                SummaryStatWell(
                    title: "완료 미션",
                    value: completedMissionCount,
                    unit: "개",
                    icon: "checkmark.seal.fill",
                    tint: .green
                )

                SummaryStatWell(
                    title: "추억 사진",
                    value: photoCount,
                    unit: "장",
                    icon: "photo.on.rectangle.angled",
                    tint: .orange
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 4)
        }
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct SummaryStatWell: View {
    let title: String
    let value: Int
    let unit: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(value)")
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(value)))
                    .foregroundStyle(.primary)

                Text(unit)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value)\(unit)")
    }
}

// MARK: - 개별 여행 일기장 카드 행 (Unary Row)

private struct TripArchiveCardRow: View {
    let trip: ArchivedTrip
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 14) {
                // 좌측 대표 썸네일 카드
                ZStack(alignment: .bottomLeading) {
                    ArchivedPhotoThumbnailView(
                        relativePath: trip.primaryCoverPhotoPath,
                        remoteURLString: trip.primaryCoverRemoteURL,
                        targetSize: CGSize(width: 110, height: 136),
                        cornerRadius: 15,
                        showGloss: true,
                        fallbackIcon: "map.fill",
                        fallbackTint: .accentColor
                    )
                    .frame(width: 92, height: 116)

                    if trip.hasRecapVideo {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text("MP4")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(6)
                    }
                }
                .frame(width: 92, height: 116)

                // 우측 에디토리얼 메타 정보
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text(trip.regionName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())

                        if trip.isDebugSample {
                            Text("샘플")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.monospaced)
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        Text(trip.formattedShortDate)
                            .font(.caption2.weight(.semibold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }

                    Text(trip.title)
                        .font(.headline.weight(.bold))
                        .fontDesign(.serif)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    // 동행자 칩 요약
                    HStack(spacing: 5) {
                        Image(systemName: trip.companionNames.count > 1 ? "person.2.fill" : "person.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Text(trip.companionSummaryText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    // 하단 달성률 · 건너뜀 · 사진 수 · 진입 화살표
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: trip.completionPercentage == 100 ? "checkmark.circle.fill" : "flag.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(trip.completionPercentage == 100 ? .green : Color.accentColor)
                                .accessibilityHidden(true)

                            Text("미션 \(trip.completedMissionCount)/\(trip.totalMissionCount)")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Color(uiColor: .tertiarySystemGroupedBackground),
                            in: Capsule()
                        )

                        if trip.skippedMissionCount > 0 {
                            Text("건너뜀 \(trip.skippedMissionCount)")
                                .font(.caption2.weight(.semibold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(
                                    Color(uiColor: .systemGray5),
                                    in: Capsule()
                                )
                        }

                        HStack(spacing: 3) {
                            Image(systemName: "photo.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text("\(trip.photoMissionRecords.count)장")
                                .font(.caption2.weight(.semibold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 4)

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.28), lineWidth: 0.7)
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            trip.skippedMissionCount > 0
                ? "\(trip.title), \(trip.regionName), \(trip.formattedDate), 미션 \(trip.totalMissionCount)개 중 \(trip.completedMissionCount)개 완료, \(trip.skippedMissionCount)개 건너뜀"
                : "\(trip.title), \(trip.regionName), \(trip.formattedDate), 미션 \(trip.totalMissionCount)개 중 \(trip.completedMissionCount)개 완료"
        )
        .accessibilityHint("탭하면 여행 상세 일기장을 엽니다. 왼쪽으로 밀면 삭제할 수 있습니다.")
    }
}

// MARK: - DEBUG 전용 시뮬레이터 테스트 배너 (Release 빌드에서 자동 제외)

#if DEBUG
private struct DebugSampleGeneratorBanner: View {
    let isCreating: Bool
    let createdCount: Int
    let onGenerate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("DEBUG")
                    .font(.caption2.weight(.black))
                    .fontDesign(.monospaced)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.16), in: Capsule())

                Text("시뮬레이터 기록함 빠른 검증")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer()

                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.caption)
                    .foregroundStyle(.orange.opacity(0.85))
                    .symbolEffect(.bounce, value: createdCount)
                    .accessibilityHidden(true)
            }

            Text("카메라·GPS 없이도 가상 코스, 완료된 미션, 더미 엽서 사진 및 샘플 리캡 MP4가 포함된 완료 여행을 즉시 저장할 수 있어요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onGenerate) {
                HStack(spacing: 8) {
                    if isCreating {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                        Text("샘플 여행·사진·MP4 생성 중...")
                            .font(.footnote.weight(.bold))
                    } else {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                        Text("샘플 완료 여행 1건 생성")
                            .font(.footnote.weight(.bold))
                    }
                }
                .foregroundStyle(isCreating ? Color(.secondaryLabel) : .white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    isCreating ? Color(uiColor: .tertiarySystemFill) : Color.orange,
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)
            .disabled(isCreating)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        }
    }
}
#endif

// MARK: - Preview

#Preview("빈 기록함") {
    NavigationStack {
        TripArchiveListView()
    }
    .modelContainer(for: [ArchivedTrip.self, ArchivedMissionRecord.self], inMemory: true)
}

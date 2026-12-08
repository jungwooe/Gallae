import SwiftUI

struct MissionBoardView: View {
    @State private var viewModel: MissionBoardViewModel
    @State private var inviteSheetSession: RoomSession?
    @State private var verificationTarget: MissionVerificationTarget?
    @State private var skipTargetMission: RoomMission?
    @State private var mapDestination: MapNavigationDestination?
    @State private var showRecapSheet = false
    @State private var showLeaveRoomDialog = false
    @State private var appeared = false

    private let verificationService: any MissionVerifying
    private let onExitRoom: (() -> Void)?

    @Namespace private var dayChipNamespace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        session: RoomSession,
        roomService: any RoomServicing = CompanionRoomService.shared,
        routeService: any RoutePlanning = RouteAPIService(),
        verificationService: any MissionVerifying = MissionVerificationAPIService.shared,
        mediaStorage: any MissionMediaStoring = LocalMissionMediaStorage.shared,
        onExitRoom: (() -> Void)? = nil
    ) {
        self.verificationService = verificationService
        self.onExitRoom = onExitRoom
        _viewModel = State(
            initialValue: MissionBoardViewModel(
                session: session,
                roomService: roomService,
                routeService: routeService,
                mediaStorage: mediaStorage
            )
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(spacing: 20) {
                    // 1. 방 상태 · 동행자 · 진행률 헤더 카드
                    MissionProgressHeaderCard(
                        regionName: viewModel.selectedDayRoute?.regionName ?? viewModel.room.regionName,
                        inviteCode: viewModel.room.inviteCode,
                        connectionState: viewModel.connectionState,
                        isHostProxyMode: viewModel.isHostProxyMode,
                        partySizeTitle: viewModel.room.itinerary.partySize.title,
                        members: viewModel.members,
                        currentMemberName: viewModel.currentMember.nickname,
                        completedCount: viewModel.completedCountForSelectedDay,
                        skippedCount: viewModel.skippedCountForSelectedDay,
                        resolvedCount: viewModel.resolvedCountForSelectedDay,
                        totalCount: viewModel.totalCountForSelectedDay,
                        progressRatio: viewModel.progressRatioForSelectedDay,
                        progressPercentage: viewModel.progressPercentageForSelectedDay,
                        appeared: appeared,
                        onTapInvite: {
                            inviteSheetSession = viewModel.currentSessionSnapshot
                        }
                    )

                    // 다일 일정일 때 일차 선택 칩
                    if viewModel.availableDays.count > 1 {
                        daySelectorStrip
                    }

                    // Supabase 일시 오류 등 친화적 안내 & 재시도 배너
                    if let syncError = viewModel.syncErrorInfo {
                        FriendlyErrorBannerView(
                            errorInfo: syncError,
                            onRetry: {
                                Task { await viewModel.retryLastFailedAction() }
                            },
                            onDismiss: {
                                withAnimation(boardSpring) {
                                    viewModel.dismissSyncError()
                                }
                            }
                        )
                        .transition(.opacity)
                    }

                    // 2. 현재 수행할 '다음 미션' 히어로 카드 (완료 시 스프링 전환으로 다음 미션 자동 승격)
                    Group {
                        if let activeMission = viewModel.activeMission {
                            let activeStop = viewModel.stopDetail(for: activeMission)
                            ActiveMissionHeroCard(
                                mission: activeMission,
                                stopDetail: activeStop,
                                isUpdating: viewModel.updatingMissionIDs.contains(activeMission.id),
                                isSwapping: viewModel.swappingMissionIDs.contains(activeMission.id),
                                onNavigate: viewModel.navigationDestination(for: activeMission).map { destination in
                                    {
                                        HapticsManager.shared.playSelectionTick()
                                        mapDestination = destination
                                    }
                                },
                                onVerify: {
                                    verificationTarget = MissionVerificationTarget(
                                        mission: activeMission,
                                        stopDetail: activeStop
                                    )
                                },
                                onSwap: {
                                    Task {
                                        await viewModel.swapMission(activeMission)
                                    }
                                },
                                onSkip: {
                                    HapticsManager.shared.playSelectionTick()
                                    skipTargetMission = activeMission
                                }
                            )
                            .id(activeMission.id)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .asymmetric(
                                        insertion: .scale(scale: 0.94, anchor: .top)
                                            .combined(with: .move(edge: .bottom))
                                            .combined(with: .opacity),
                                        removal: .scale(scale: 0.96, anchor: .top)
                                            .combined(with: .opacity)
                                    )
                            )
                        } else if viewModel.isSelectedDayCompleted {
                            DayCompletedCelebrationCard(
                                dayNumber: viewModel.selectedDayNumber,
                                regionName: viewModel.selectedDayRoute?.regionName ?? viewModel.room.regionName,
                                completedCount: viewModel.completedCountForSelectedDay,
                                skippedCount: viewModel.skippedCountForSelectedDay,
                                isTripCompleted: viewModel.isTripCompleted,
                                isHostProxyMode: viewModel.isHostProxyMode,
                                nextUnfinishedDay: viewModel.nextUnfinishedDayNumber,
                                celebrationTrigger: viewModel.celebrationTrigger,
                                onSelectNextDay: { nextDay in
                                    withAnimation(boardSpring) {
                                        viewModel.selectDay(nextDay)
                                    }
                                },
                                onOpenRecap: {
                                    showRecapSheet = true
                                }
                            )
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.92).combined(with: .opacity)
                            )
                        }
                    }
                    .animation(heroSwapSpring, value: viewModel.activeMission?.id)
                    .animation(heroSwapSpring, value: viewModel.activeMission?.placeId)
                    .animation(heroSwapSpring, value: viewModel.isSelectedDayCompleted)

                    // 3. 로컬 Mock 모드 실시간 동행자 완료 시뮬레이션 바 (Supabase 미연동 · 일반 동행 방 전용)
                    if viewModel.connectionMode == .mockLocal, !viewModel.isHostProxyMode, viewModel.activeMission != nil {
                        MockCompanionSimulatorBar(
                            onSimulate: {
                                Task {
                                    await viewModel.simulateCompanionCompletingActiveMission()
                                }
                            }
                        )
                    }

                    // 4. 전체 미션 타임라인 보드
                    missionTimelineSection

                    // 5. 여행 종료 추억 리캡 슬라이드쇼 진입 배너 카드
                    TripRecapLaunchCard(
                        savedPhotoCount: viewModel.savedPhotoCount,
                        completedMissionCount: viewModel.overallCompletedCount,
                        skippedMissionCount: viewModel.overallSkippedCount,
                        isTripCompleted: viewModel.isTripCompleted,
                        onOpenRecap: {
                            showRecapSheet = true
                        }
                    )
                }
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 36)
            }
            .background(Color(.systemGroupedBackground))

            // 실시간 동행자 동기화 알림 토스트 배너
            if let banner = viewModel.activityBanner {
                RealtimeActivityToast(banner: banner)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                    .zIndex(10)
            }

            // 미션 인증 완료 축하 파티클 버스트 (스프링 물리 + Reduce Motion 대응)
            MissionCelebrationBurstView(trigger: viewModel.celebrationTrigger)
                .zIndex(12)
        }
        .animation(heroSwapSpring, value: viewModel.activityBanner)
        .navigationTitle(viewModel.isHostProxyMode ? "미션 보드" : "실시간 미션 보드")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showRecapSheet = true
                } label: {
                    Label("추억 리캡", systemImage: "film.stack")
                }

                if !viewModel.isHostProxyMode {
                    Button {
                        inviteSheetSession = viewModel.currentSessionSnapshot
                    } label: {
                        Label("동행자 초대", systemImage: "qrcode")
                    }
                }

                Menu {
                    Button {
                        HapticsManager.shared.playSelectionTick()
                        inviteSheetSession = viewModel.currentSessionSnapshot
                    } label: {
                        Label("초대 코드 · QR 확인", systemImage: "qrcode")
                    }

                    Divider()

                    Button(role: .destructive) {
                        HapticsManager.shared.playSelectionTick()
                        showLeaveRoomDialog = true
                    } label: {
                        Label("방 나가기", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Label("더보기", systemImage: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog(
            "이 여행 방에서 나가시겠어요?",
            isPresented: $showLeaveRoomDialog,
            titleVisibility: .visible
        ) {
            Button("방 나가기", role: .destructive) {
                viewModel.leaveRoom()
                if let onExitRoom {
                    onExitRoom()
                } else {
                    dismiss()
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("방에서 나가면 홈 화면의 '진행 중인 여행 이어하기' 배너가 초기화됩니다. 초대 코드(\(viewModel.room.inviteCode))로 언제든 다시 입장할 수 있어요.")
        }
        .mapNavigationDialog(destination: $mapDestination)
        .sheet(item: $inviteSheetSession) { snapshot in
            RoomInviteSheet(
                session: snapshot,
                primaryActionTitle: nil,
                onPrimaryAction: nil
            )
        }
        .sheet(item: $verificationTarget) { target in
            MissionVerificationSheet(
                target: target,
                verificationService: verificationService,
                onVerified: { response, photo in
                    await viewModel.completeMissionAfterVerification(
                        target.mission,
                        response: response,
                        photo: photo
                    )
                }
            )
        }
        .sheet(item: $skipTargetMission) { mission in
            MissionSkipReasonSheet(
                mission: mission,
                onConfirmSkip: { reason in
                    Task {
                        await viewModel.skipMission(mission, reason: reason)
                    }
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showRecapSheet) {
            TripRecapSlideshowView(
                room: viewModel.room,
                members: viewModel.members,
                missions: viewModel.missions,
                verificationComments: viewModel.verificationComments,
                verificationModes: viewModel.verificationModes,
                currentMemberName: viewModel.currentMember.nickname,
                mediaStorage: viewModel.mediaStorage,
                onTripFinished: {
                    viewModel.leaveRoom()
                    if let onExitRoom {
                        onExitRoom()
                    } else {
                        dismiss()
                    }
                }
            )
        }
        .task {
            appeared = true
            viewModel.persistActiveRoomState()
            await viewModel.observeRealtimeEvents()
        }
    }

    // MARK: - 다일 여행 일차 선택 칩

    private var daySelectorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.availableDays, id: \.dayNumber) { day in
                    let isSelected = day.dayNumber == viewModel.selectedDayNumber
                    let dayMissions = viewModel.missions.filter { $0.dayNumber == day.dayNumber }
                    let dayProgress = RoomMissionProgressSummary.evaluate(missions: dayMissions)

                    Button {
                        withAnimation(boardSpring) {
                            viewModel.selectDay(day.dayNumber)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(day.dayNumber)일차")
                                .font(.footnote.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()

                            Text(day.regionName)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)

                            Text("\(dayProgress.resolvedCount)/\(dayProgress.totalCount)")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    isSelected ? .white.opacity(0.22) : Color(.tertiarySystemFill),
                                    in: Capsule()
                                )
                        }
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.accentColor)
                                    .matchedGeometryEffect(id: "missionDayChip", in: dayChipNamespace)
                            } else {
                                Capsule()
                                    .fill(Color(.secondarySystemGroupedBackground))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.dayNumber)일차 \(day.regionName), \(dayProgress.totalCount)개 중 \(dayProgress.completedCount)개 완료, \(dayProgress.skippedCount)개 건너뜀")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 전체 미션 타임라인 리스트

    private var missionTimelineSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("미션 타임라인")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer()

                Text(
                    viewModel.overallSkippedCount > 0
                        ? "완료 \(viewModel.overallCompletedCount) · 건너뜀 \(viewModel.overallSkippedCount) / \(viewModel.overallTotalCount)"
                        : "전체 \(viewModel.overallCompletedCount)/\(viewModel.overallTotalCount) 완료"
                )
                    .font(.caption.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            if viewModel.missionsForSelectedDay.isEmpty {
                ContentUnavailableView {
                    Label("아직 준비된 미션이 없어요", systemImage: "flag.slash")
                        .font(.headline.weight(.bold))
                } description: {
                    Text("동행자 방의 실시간 미션 목록을 아직 불러오지 못했거나 이 일차에 등록된 미션이 없어요.")
                        .font(.footnote)
                } actions: {
                    HStack(spacing: 10) {
                        Button {
                            HapticsManager.shared.playSelectionTick()
                            Task { await viewModel.refreshLatestRoomState() }
                        } label: {
                            Label("미션 새로고침", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .buttonStyle(.tactileSelection)

                        Button {
                            HapticsManager.shared.playSelectionTick()
                            inviteSheetSession = viewModel.currentSessionSnapshot
                        } label: {
                            Label("방 정보 보기", systemImage: "qrcode")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.tactileSelection)
                    }
                }
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(viewModel.missionsForSelectedDay.enumerated()), id: \.element.id) { index, mission in
                        let isActive = viewModel.activeMission?.id == mission.id
                        let stop = viewModel.stopDetail(for: mission)
                        MissionTimelineCard(
                            mission: mission,
                            stopDetail: stop,
                            isActive: isActive,
                            isUpdating: viewModel.updatingMissionIDs.contains(mission.id),
                            isSwapping: viewModel.swappingMissionIDs.contains(mission.id),
                            aiComment: viewModel.verificationComments[mission.id],
                            isSoftLockPassed: viewModel.softLockPassedMissionIDs.contains(mission.id),
                            isPhotoOnlyVerified: viewModel.photoOnlyMissionIDs.contains(mission.id),
                            onNavigate: viewModel.navigationDestination(for: mission).map { destination in
                                {
                                    HapticsManager.shared.playSelectionTick()
                                    mapDestination = destination
                                }
                            },
                            onVerify: {
                                verificationTarget = MissionVerificationTarget(
                                    mission: mission,
                                    stopDetail: stop
                                )
                            },
                            onSwap: {
                                Task {
                                    await viewModel.swapMission(mission)
                                }
                            },
                            onSkip: {
                                HapticsManager.shared.playSelectionTick()
                                skipTargetMission = mission
                            },
                            onRestore: {
                                Task {
                                    await viewModel.restoreSkippedMission(mission)
                                }
                            },
                            onToggle: {
                                Task {
                                    await viewModel.toggleMission(mission)
                                }
                            }
                        )
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(
                            reduceMotion
                                ? .easeOut(duration: 0.14)
                                : .spring(response: 0.45, dampingFraction: 0.80)
                                    .delay(min(Double(index) * 0.055, 0.35)),
                            value: appeared
                        )
                    }
                }
                .animation(boardSpring, value: viewModel.missionsForSelectedDay)
            }
        }
    }

    private var boardSpring: Animation {
        reduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.38, dampingFraction: 0.78)
    }

    private var heroSwapSpring: Animation {
        reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.44, dampingFraction: 0.72)
    }
}

// MARK: - 1. 방 상태 & 진행률 헤더 카드

private struct MissionProgressHeaderCard: View {
    let regionName: String
    let inviteCode: String
    let connectionState: RealtimeConnectionState
    let isHostProxyMode: Bool
    let partySizeTitle: String
    let members: [RoomMember]
    let currentMemberName: String
    let completedCount: Int
    let skippedCount: Int
    let resolvedCount: Int
    let totalCount: Int
    let progressRatio: Double
    let progressPercentage: Int
    let appeared: Bool
    let onTapInvite: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(isHostProxyMode ? Color.indigo : (connectionState.isLive ? Color.green : Color.orange))
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)

                        Text(isHostProxyMode ? "방장이 대표로 기록 중" : connectionState.statusText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    Text(regionName)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 8)

                if isHostProxyMode {
                    HostProxyModeBadge()
                } else {
                    Button(action: onTapInvite) {
                        HStack(spacing: 5) {
                            Image(systemName: "qrcode")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)

                            Text(inviteCode)
                                .font(.footnote.weight(.bold))
                                .fontDesign(.monospaced)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.tactileSelection)
                    .accessibilityLabel("방 코드 \(inviteCode), 초대 시트 열기")
                }
            }

            // 참여 동행자 아바타 칩 스트립
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(members) { member in
                        HStack(spacing: 5) {
                            Text(member.avatarInitial)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(
                                    member.isHost ? Color.accentColor : Color.secondary.opacity(0.75),
                                    in: Circle()
                                )

                            Text(member.nickname)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)

                            if member.isHost {
                                Image(systemName: "crown.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                            } else if member.nickname == currentMemberName {
                                Text("나")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.leading, 4)
                        .padding(.trailing, 9)
                        .padding(.vertical, 4)
                        .background(
                            Color(.tertiarySystemGroupedBackground),
                            in: Capsule()
                        )
                    }

                    if isHostProxyMode {
                        HStack(spacing: 4) {
                            Image(systemName: "person.2.fill")
                                .font(.caption2)
                                .foregroundStyle(.indigo)
                                .accessibilityHidden(true)

                            Text("\(partySizeTitle) · 대표 기록")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            Color(.tertiarySystemGroupedBackground),
                            in: Capsule()
                        )
                    }
                }
            }

            // 진행률 카운터 & 스프링 애니메이션 프로그레스 바
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 5) {
                        Text(skippedCount > 0 ? "오늘 미션 진행률" : "오늘 미션 달성률")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Text("\(resolvedCount)/\(totalCount)")
                            .font(.caption.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.primary)

                        if skippedCount > 0 {
                            Text("완료 \(completedCount) · 건너뜀 \(skippedCount)")
                                .font(.caption2.weight(.semibold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }

                    Spacer()

                    HStack(spacing: 1) {
                        Text("\(progressPercentage)")
                            .font(.title3.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(progressPercentage)))
                            .foregroundStyle(progressPercentage == 100 ? Color.green : Color.accentColor)

                        Text("%")
                            .font(.caption.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(.tertiarySystemFill))
                            .frame(height: 8)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: progressPercentage == 100
                                        ? [Color.green, Color.mint]
                                        : [Color.accentColor, Color.accentColor.opacity(0.78)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(
                                width: max(
                                    progressRatio > 0 ? 12 : 0,
                                    geo.size.width * (appeared ? progressRatio : 0)
                                ),
                                height: 8
                            )
                            .animation(
                                reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.52, dampingFraction: 0.78),
                                value: progressRatio
                            )
                            .animation(
                                reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.56, dampingFraction: 0.82),
                                value: appeared
                            )
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }
}

// MARK: - 1.5 대표 기록 모드 간결 뱃지

private struct HostProxyModeBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "person.crop.circle.badge.checkmark")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)

            Text("대표 기록 모드")
                .font(.caption.weight(.bold))
        }
        .foregroundStyle(.indigo)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.indigo.opacity(0.12), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color.indigo.opacity(0.26), lineWidth: 0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("대표 기록 모드 활성화됨, 우측 상단 더보기 메뉴에서 초대 코드를 확인할 수 있습니다")
    }
}

// MARK: - 2. 현재 도전 중인 '다음 미션' 히어로 카드

private struct ActiveMissionHeroCard: View {
    let mission: RoomMission
    let stopDetail: RouteStopItem?
    let isUpdating: Bool
    let isSwapping: Bool
    let onNavigate: (() -> Void)?
    let onVerify: () -> Void
    let onSwap: () -> Void
    let onSkip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label(isSwapping ? "장소 교체 중" : "지금 도전할 미션", systemImage: isSwapping ? "arrow.triangle.2.circlepath" : "flag.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())

                Text("\(mission.stopOrder)번째 스팟")
                    .font(.caption.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Spacer()

                if let stopDetail {
                    Text("\(stopDetail.arrivalTime)–\(stopDetail.departureTime)")
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Menu {
                    Button {
                        onSwap()
                    } label: {
                        Label("다른 장소로 교체", systemImage: "arrow.triangle.2.circlepath")
                    }

                    Button {
                        onSkip()
                    } label: {
                        Label("이 장소 건너뛰기", systemImage: "forward.end.fill")
                    }
                } label: {
                    Group {
                        if isSwapping {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "ellipsis.circle")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
                }
                .disabled(isUpdating)
                .accessibilityLabel("\(mission.placeName) 더보기 메뉴")
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: mission.category.iconName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(mission.category.tintColor, in: Circle())
                        .accessibilityHidden(true)

                    Text(mission.placeName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .contentTransition(.opacity)
                }

                Text(mission.missionContent)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }

            HStack(spacing: 10) {
                if let onNavigate {
                    Button(action: onNavigate) {
                        Label("길찾기", systemImage: "location.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 14)
                            .background(
                                Color.accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                    }
                    .buttonStyle(.tactileSelection)
                    .accessibilityLabel("\(mission.placeName) 외부 지도 앱으로 길찾기")
                }

                Button(action: onVerify) {
                    HStack(spacing: 8) {
                        if isUpdating {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        } else {
                            Image(systemName: "camera.viewfinder")
                                .font(.body.weight(.semibold))
                                .accessibilityHidden(true)
                        }

                        Text(isSwapping ? "장소 교체 중..." : "미션 인증하기")
                            .font(.headline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        Color.accentColor,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .buttonStyle(.tactileSelection)
                .disabled(isUpdating)
                .accessibilityLabel("\(mission.placeName) 현장 GPS 및 AI 사진 미션 인증하기")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 4)
        }
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }
}

// MARK: - 3. 일차 미션 100% 완료 축하 카드

private struct DayCompletedCelebrationCard: View {
    let dayNumber: Int
    let regionName: String
    let completedCount: Int
    let skippedCount: Int
    let isTripCompleted: Bool
    let isHostProxyMode: Bool
    let nextUnfinishedDay: Int?
    let celebrationTrigger: Int
    let onSelectNextDay: (Int) -> Void
    let onOpenRecap: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: isTripCompleted ? "party.popper.fill" : "checkmark.seal.fill")
                .font(.largeTitle)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.green)
                .symbolEffect(.bounce, value: celebrationTrigger)
                .accessibilityHidden(true)

            Text(isTripCompleted ? "\(regionName) 여행 미션 완료!" : "\(dayNumber)일차 \(regionName) 미션 완주!")
                .font(.headline)
                .foregroundStyle(.primary)

            Text(summaryMessage)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 10) {
                if let nextUnfinishedDay {
                    Button {
                        onSelectNextDay(nextUnfinishedDay)
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(nextUnfinishedDay)일차 이동")
                                .font(.subheadline.weight(.semibold))
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.green, in: Capsule())
                    }
                    .buttonStyle(.tactileSelection)
                }

                Button(action: onOpenRecap) {
                    Label(isTripCompleted ? "여행 종료 · 추억 리캡" : "추억 리캡 만들기", systemImage: "film.stack")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isTripCompleted && nextUnfinishedDay == nil ? .white : Color.accentColor)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            isTripCompleted && nextUnfinishedDay == nil
                                ? Color.accentColor
                                : Color.accentColor.opacity(0.14),
                            in: Capsule()
                        )
                }
                .buttonStyle(.tactileSelection)
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.green.opacity(0.28), lineWidth: 1.5)
        }
    }

    private var summaryMessage: String {
        if skippedCount > 0 {
            if isTripCompleted {
                return "완료 \(completedCount)곳 · 건너뜀 \(skippedCount)곳으로 일정을 마무리했어요. 이제 여행을 종료하고 리캡을 확인할 수 있어요."
            }
            return "완료 \(completedCount)곳 · 건너뜀 \(skippedCount)곳으로 오늘 일정을 마무리했어요."
        }
        if isHostProxyMode {
            return "대표 기록 모드로 오늘 코스의 모든 미션을 성공적으로 완료했어요."
        }
        return "동행자와 함께 오늘 코스의 모든 미션을 성공적으로 완료했어요."
    }
}

// MARK: - 3.5 여행 종료 추억 리캡 슬라이드쇼 진입 카드

private struct TripRecapLaunchCard: View {
    let savedPhotoCount: Int
    let completedMissionCount: Int
    let skippedMissionCount: Int
    let isTripCompleted: Bool
    let onOpenRecap: () -> Void

    var body: some View {
        Button(action: onOpenRecap) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: isTripCompleted ? [Color.green, Color.teal] : [Color.accentColor, Color.indigo],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)

                    Image(systemName: "film.stack.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("여행 종료 · 추억 리캡 슬라이드쇼")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)

                        if isTripCompleted {
                            Text("리캡 가능")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }
                    }

                    Text(subtitleText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        (isTripCompleted ? Color.green : Color.accentColor).opacity(0.24),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityLabel("여행 종료 추억 리캡 슬라이드쇼 열기")
    }

    private var subtitleText: String {
        if savedPhotoCount > 0 {
            if skippedMissionCount > 0 {
                return "인증 사진 \(savedPhotoCount)장으로 리캡 만들기 (건너뛴 \(skippedMissionCount)곳 자동 제외)"
            }
            return "인증 사진 \(savedPhotoCount)장으로 음악·트랜지션 MP4 영상 만들기"
        }
        if skippedMissionCount > 0 {
            return "완료 \(completedMissionCount)곳 · 건너뜀 \(skippedMissionCount)곳 · 여행 마무리 및 기록함 저장"
        }
        return "완료 미션 \(completedMissionCount)개 · 여행 마무리 및 기록함 저장"
    }
}

// MARK: - 4. Mock 모드 동행자 실시간 완료 시뮬레이션 바

private struct MockCompanionSimulatorBar: View {
    let onSimulate: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("동행자 실시간 체험")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("동행자가 미션을 완료하면 화면에 바로 반영되는 흐름을 체험해 보세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button("동행자 완료", action: onSimulate)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
                .buttonStyle(.tactileSelection)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
    }
}

// MARK: - 5. 개별 미션 타임라인 행 카드

private struct MissionTimelineCard: View {
    let mission: RoomMission
    let stopDetail: RouteStopItem?
    let isActive: Bool
    let isUpdating: Bool
    let isSwapping: Bool
    let aiComment: String?
    let isSoftLockPassed: Bool
    let isPhotoOnlyVerified: Bool
    let onNavigate: (() -> Void)?
    let onVerify: () -> Void
    let onSwap: () -> Void
    let onSkip: () -> Void
    let onRestore: () -> Void
    let onToggle: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                ZStack {
                    Circle()
                        .fill(circleFillColor)
                        .frame(width: 30, height: 30)

                    if isUpdating {
                        ProgressView()
                            .controlSize(.mini)
                    } else if mission.isCompleted {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                    } else if mission.isSkipped {
                        Image(systemName: "forward.end.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Text("\(mission.stopOrder)")
                            .font(.caption.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(isActive ? .white : .secondary)
                    }
                }
            }
            .buttonStyle(.tactileSelection)
            .disabled(isUpdating || mission.isSkipped)
            .accessibilityLabel(circleAccessibilityLabel)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(mission.placeName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(mission.isResolved ? .secondary : .primary)
                        .strikethrough(mission.isCompleted, color: .secondary)

                    Text(mission.category.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(mission.isSkipped ? .secondary : mission.category.tintColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            mission.isSkipped
                                ? Color(.tertiarySystemFill)
                                : mission.category.tintColor.opacity(0.12),
                            in: Capsule()
                        )

                    if isSwapping {
                        Text("교체 중")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    } else if mission.isSkipped {
                        Text("건너뜀")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(.systemGray5), in: Capsule())
                    } else if isActive {
                        Text("진행 중")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }

                    Spacer(minLength: 0)

                    if mission.isPending || mission.isSkipped {
                        Menu {
                            if mission.isPending {
                                Button {
                                    onSwap()
                                } label: {
                                    Label("다른 장소로 교체", systemImage: "arrow.triangle.2.circlepath")
                                }

                                Button {
                                    onSkip()
                                } label: {
                                    Label("이 장소 건너뛰기", systemImage: "forward.end.fill")
                                }
                            } else if mission.isSkipped {
                                Button {
                                    onRestore()
                                } label: {
                                    Label("건너뛰기 취소 (다시 진행)", systemImage: "arrow.uturn.backward")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 26, height: 22)
                                .contentShape(Rectangle())
                        }
                        .disabled(isUpdating)
                        .accessibilityLabel("\(mission.placeName) 미션 옵션")
                    }
                }

                Text(mission.missionContent)
                    .font(.footnote)
                    .foregroundStyle(mission.isResolved ? .tertiary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if mission.isCompleted, let actor = mission.completedBy {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.caption2)
                                .foregroundStyle(.green)
                                .accessibilityHidden(true)

                            Text("\(actor)님 완료")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)

                            if isPhotoOnlyVerified {
                                Text("사진 단독 인증")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.indigo)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.indigo.opacity(0.12), in: Capsule())
                            }

                            if isSoftLockPassed {
                                Text("신뢰 통과")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.green.opacity(0.12), in: Capsule())
                            }

                            if let timeText = mission.formattedCompletedTime {
                                Text("· \(timeText)")
                                    .font(.caption2)
                                    .fontDesign(.rounded)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let aiComment, !aiComment.isEmpty {
                            Text("AI: “\(aiComment)”")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 2)
                } else if mission.isSkipped {
                    HStack(alignment: .center, spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "forward.end.fill")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)

                            Text(skippedMetadataText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button(action: onVerify) {
                            Label("미션 인증하기", systemImage: "camera.viewfinder")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color(.tertiaryLabel))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(true)
                        .accessibilityLabel("\(mission.placeName) 건너뛴 미션으로 인증 비활성화됨")
                    }
                    .padding(.top, 4)
                } else {
                    HStack(alignment: .center, spacing: 6) {
                        if let stopDetail {
                            Text("예상 방문 \(stopDetail.arrivalTime)–\(stopDetail.departureTime)")
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if let onNavigate {
                            Button(action: onNavigate) {
                                Label("길찾기", systemImage: "location.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        Color(.tertiarySystemGroupedBackground),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.tactileSelection)
                            .accessibilityLabel("\(mission.placeName) 길찾기")
                        }

                        Button(action: onVerify) {
                            Label("미션 인증하기", systemImage: "camera.viewfinder")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isActive ? .white : Color.accentColor)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    isActive ? Color.accentColor : Color.accentColor.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.tactileSelection)
                        .disabled(isUpdating)
                        .accessibilityLabel("\(mission.placeName) 미션 인증하기")
                    }
                    .padding(.top, 4)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(mission.isSkipped ? Color(.tertiarySystemGroupedBackground) : Color(.secondarySystemGroupedBackground))
                .overlay {
                    if isActive {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.accentColor.opacity(0.08))
                    }
                }
        }
        .overlay {
            if isActive {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1.5)
            } else if mission.isSkipped {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(.separator).opacity(0.30), lineWidth: 0.8)
            }
        }
    }

    private var circleFillColor: Color {
        if mission.isCompleted {
            return .green
        }
        if mission.isSkipped {
            return Color(.systemGray5)
        }
        return isActive ? Color.accentColor : Color(.tertiarySystemFill)
    }

    private var circleAccessibilityLabel: String {
        if mission.isCompleted {
            return "\(mission.placeName) 미션 완료됨, 다시 누르면 취소"
        }
        if mission.isSkipped {
            return "\(mission.placeName) 건너뛴 미션"
        }
        return "\(mission.placeName) 미션 완료 표시"
    }

    private var skippedMetadataText: String {
        var parts: [String] = []
        if let actor = mission.skippedBy, !actor.isEmpty {
            parts.append("\(actor)님 건너뜀")
        } else {
            parts.append("건너뛴 장소")
        }
        if let reason = mission.skipReason, !reason.isEmpty {
            parts.append(reason)
        }
        if let timeText = mission.formattedSkippedTime {
            parts.append(timeText)
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 5.5 미션 건너뛰기 사유 선택 시트

private struct MissionSkipReasonSheet: View {
    let mission: RoomMission
    let onConfirmSkip: (String) -> Void

    @State private var selectedReason: MissionSkipReason = .closedOrWaiting
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.end.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Text(mission.placeName)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.primary)
                    }

                    Text("휴무·웨이팅이나 일정 변경으로 방문이 어렵다면 건너뛸 수 있어요. 건너뛴 장소는 리캡 영상에서 자동으로 제외되며 여행 완료 진행을 막지 않아요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 10) {
                    ForEach(MissionSkipReason.allCases) { reason in
                        let isSelected = selectedReason == reason
                        Button {
                            haptics.playSelectionTick()
                            withAnimation(
                                reduceMotion
                                    ? .easeOut(duration: 0.14)
                                    : .spring(response: 0.35, dampingFraction: 0.72)
                            ) {
                                selectedReason = reason
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: reason.iconName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                    .frame(width: 24)
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reason.title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.primary)

                                    Text(reason.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 4)

                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color(.tertiaryLabel))
                                    .contentTransition(.symbolEffect(.replace))
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(
                                isSelected
                                    ? Color.accentColor.opacity(0.09)
                                    : Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.accentColor.opacity(0.45) : Color(.separator).opacity(0.28),
                                        lineWidth: isSelected ? 1.5 : 0.8
                                    )
                            }
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("\(reason.title), \(reason.subtitle)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                Spacer(minLength: 0)

                Button {
                    onConfirmSkip(selectedReason.rawValue)
                    dismiss()
                } label: {
                    Label("이 장소 건너뛰기", systemImage: "forward.end.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            Color(.secondaryLabel),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                }
                .buttonStyle(.tactileSelection)
            }
            .padding(20)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("장소 건너뛰기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 6. 실시간 동기화 플로팅 토스트

private struct RealtimeActivityToast: View {
    let banner: RealtimeActivityBanner

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: banner.iconName)
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.green)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(banner.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: 680)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
    }
}

// MARK: - Xcode Previews

#Preview("실시간 미션 보드 (라이트)") {
    NavigationStack {
        MissionBoardView(
            session: PreviewRoomService.sampleSession(),
            roomService: PreviewRoomService(),
            routeService: PreviewRouteAPIService(),
            verificationService: PreviewMissionVerificationService()
        )
    }
}

#Preview("방장 대표 기록 모드") {
    NavigationStack {
        MissionBoardView(
            session: PreviewRoomService.sampleSession(isHostProxyMode: true),
            roomService: PreviewRoomService(),
            routeService: PreviewRouteAPIService(),
            verificationService: PreviewMissionVerificationService()
        )
    }
}

#Preview("실시간 미션 보드 (다크)") {
    NavigationStack {
        MissionBoardView(
            session: PreviewRoomService.sampleSession(),
            roomService: PreviewRoomService(),
            routeService: PreviewRouteAPIService(),
            verificationService: PreviewMissionVerificationService()
        )
    }
    .preferredColorScheme(.dark)
}

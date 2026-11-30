import SwiftUI

private struct JoinRoomSheetRequest: Identifiable {
    let id = UUID()
    let prefilledCode: String?
}

struct TravelSetupView: View {
    @State private var viewModel: TravelSetupViewModel
    @State private var joinSheetRequest: JoinRoomSheetRequest?
    @Binding var pendingInviteCode: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    init(
        viewModel: TravelSetupViewModel = TravelSetupViewModel(),
        pendingInviteCode: Binding<String?> = .constant(nil)
    ) {
        _viewModel = State(initialValue: viewModel)
        _pendingInviteCode = pendingInviteCode
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // 최상단 진행 중인 여행 자동 복원 배너 (앱 재실행 시 탭 한 번으로 미션 보드 복귀)
                if let activeRoom = viewModel.activeRoom {
                    ResumeActiveTripBanner(
                        record: activeRoom,
                        isResuming: viewModel.isResumingActiveRoom,
                        onResume: {
                            haptics.playSuccessConfirm()
                            Task {
                                await viewModel.resumeActiveRoom()
                            }
                        }
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                }

                // 상단 동행자 방 합류 진입 카드 버튼 ([초대 코드로 방 입장하기])
                JoinRoomEntryBannerButton {
                    haptics.playSelectionTick()
                    joinSheetRequest = JoinRoomSheetRequest(prefilledCode: nil)
                }

                TravelSetupHeaderView(
                    completedStepCount: viewModel.completedStepCount,
                    totalStepCount: viewModel.totalStepCount,
                    isReadyToStart: viewModel.isReadyToStart
                )

                TransportSectionView(
                    selectedTransport: viewModel.selectedTransport,
                    onSelect: { mode in
                        haptics.playSelectionTick()
                        withAnimation(selectionAnimation) {
                            viewModel.selectedTransport = mode
                        }
                    }
                )

                DurationSectionView(
                    selectedDuration: viewModel.selectedDuration,
                    onSelect: { duration in
                        haptics.playSelectionTick()
                        withAnimation(selectionAnimation) {
                            viewModel.selectedDuration = duration
                        }
                    }
                )

                PartyRelationshipSectionView(
                    selectedPartySize: viewModel.selectedPartySize,
                    selectedRelationship: viewModel.selectedRelationship,
                    availableRelationships: viewModel.availableRelationships,
                    onSelectPartySize: { size in
                        haptics.playDrawerExpand()
                        withAnimation(drawerAnimation) {
                            viewModel.selectedPartySize = size
                        }
                    },
                    onSelectRelationship: { relationship in
                        haptics.playSelectionTick()
                        withAnimation(selectionAnimation) {
                            viewModel.selectedRelationship = relationship
                        }
                    }
                )

                RegionSectionView(
                    mode: viewModel.regionSelectionMode,
                    regions: viewModel.regions,
                    selectedRegion: viewModel.selectedRegion,
                    dataSourceState: viewModel.dataSourceState,
                    randomRollCount: viewModel.randomRollCount,
                    onSelectMode: { mode in
                        haptics.playSelectionTick()
                        withAnimation(selectionAnimation) {
                            viewModel.selectRegionMode(mode)
                        }
                    },
                    onPickRandom: {
                        haptics.playRandomRoll()
                        withAnimation(drawerAnimation) {
                            viewModel.pickRandomRegion()
                        }
                    },
                    onSelectRegion: { region in
                        haptics.playSelectionTick()
                        withAnimation(selectionAnimation) {
                            viewModel.selectedRegion = region
                        }
                    },
                    onRefresh: {
                        haptics.playSelectionTick()
                        Task {
                            await viewModel.refreshRegions()
                        }
                    }
                )
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 32)
            .animation(drawerAnimation, value: viewModel.activeRoom)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("여행 조건 설정")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if viewModel.completedStepCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("초기화") {
                        haptics.playSelectionTick()
                        withAnimation(selectionAnimation) {
                            viewModel.resetAll()
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            TravelSetupBottomBar(
                summaryText: viewModel.selectionSummaryText,
                completedStepCount: viewModel.completedStepCount,
                totalStepCount: viewModel.totalStepCount,
                isReadyToStart: viewModel.isReadyToStart,
                isLoading: viewModel.isRecommendingRoute,
                onSubmit: {
                    haptics.playSuccessConfirm()
                    Task {
                        await viewModel.requestRecommendedRoute()
                    }
                }
            )
        }
        .navigationDestination(item: $viewModel.recommendedRoute) { route in
            RouteRecommendationView(
                initialRoute: route,
                routeService: viewModel.routeService,
                roomService: viewModel.roomService,
                onReturnHome: {
                    viewModel.recommendedRoute = nil
                    viewModel.joinedRoomSession = nil
                }
            )
        }
        .navigationDestination(item: $viewModel.joinedRoomSession) { session in
            MissionBoardView(
                session: session,
                roomService: viewModel.roomService,
                onExitRoom: {
                    viewModel.joinedRoomSession = nil
                }
            )
        }
        .sheet(item: $joinSheetRequest) { request in
            JoinRoomSheet(
                prefilledCode: request.prefilledCode,
                roomService: viewModel.roomService,
                onJoined: { session in
                    viewModel.activeRoomStore.save(session: session)
                    viewModel.joinedRoomSession = session
                }
            )
        }
        .alert("진행 중인 여행 복원 실패", item: $viewModel.resumeRoomErrorMessage) { _ in
            Button("다시 시도") {
                Task {
                    await viewModel.resumeActiveRoom()
                }
            }
            Button("배너 지우기", role: .destructive) {
                haptics.playSelectionTick()
                withAnimation(selectionAnimation) {
                    viewModel.clearActiveRoom()
                }
            }
            Button("닫기", role: .cancel) {}
        } message: { errorMessage in
            Text(errorMessage)
        }
        .onChange(of: pendingInviteCode) { _, newCode in
            guard let newCode, !newCode.isEmpty else { return }
            joinSheetRequest = JoinRoomSheetRequest(prefilledCode: newCode)
            pendingInviteCode = nil
        }
        .task {
            if let incoming = pendingInviteCode, !incoming.isEmpty {
                joinSheetRequest = JoinRoomSheetRequest(prefilledCode: incoming)
                pendingInviteCode = nil
            }
            await viewModel.loadRegionsIfNeeded()
        }
    }

    private var selectionAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.32, dampingFraction: 0.72)
    }

    private var drawerAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.38, dampingFraction: 0.80)
    }
}

// MARK: - 최상단 [진행 중인 여행 이어하기] 자동 복원 배너

private struct ResumeActiveTripBanner: View {
    let record: ActiveRoomRecord
    let isResuming: Bool
    let onResume: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconBoxSize: CGFloat = 42

    var body: some View {
        Button(action: onResume) {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor, Color.accentColor.opacity(0.78)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: iconBoxSize, height: iconBoxSize)

                    if isResuming {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    } else {
                        Image(systemName: "flag.checkered.2.crossed")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .accessibilityHidden(true)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)

                        Text("진행 중인 여행 이어하기")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                    }

                    HStack(spacing: 6) {
                        Text(record.regionName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text("·")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)

                        Text(record.inviteCode)
                            .font(.caption.weight(.bold))
                            .fontDesign(.monospaced)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 3) {
                    Text(isResuming ? "복원 중" : "이어하기")
                        .font(.caption.weight(.bold))
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.accentColor, in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
                    .overlay {
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.12), Color.accentColor.opacity(0.03)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
            }
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 4)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
            }
            .compositingGroup()
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.tactileSelection)
        .disabled(isResuming)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("진행 중인 여행 이어하기, \(record.regionName), 초대 코드 \(record.inviteCode)")
        .accessibilityHint("탭하면 미션 보드로 즉시 복귀합니다")
    }
}

// MARK: - 상단 [초대 코드로 방 입장하기] 진입 카드 버튼

private struct JoinRoomEntryBannerButton: View {
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var iconBoxSize: CGFloat = 40

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "qrcode.viewfinder")
                    .font(.body.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white)
                    .frame(width: iconBoxSize, height: iconBoxSize)
                    .background(
                        Color.accentColor,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("초대 코드로 방 입장하기")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)

                    Text("6자리 방 코드 입력 또는 QR 스캔으로 합류")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 3)
            }
            .compositingGroup()
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("초대 코드로 방 입장하기, 6자리 방 코드 입력 또는 QR 스캔")
    }
}

// MARK: - Xcode Previews (자체 Mock 데이터 사용, 네트워크 의존 없음)

#Preview("초기 화면 (라이트)") {
    NavigationStack {
        TravelSetupView(
            viewModel: TravelSetupViewModel(
                regionService: PreviewRegionAPIService(),
                routeService: PreviewRouteAPIService(),
                roomService: PreviewRoomService()
            )
        )
    }
}

#Preview("선택 완료 상태") {
    let previewVM = TravelSetupViewModel(
        regionService: PreviewRegionAPIService(),
        routeService: PreviewRouteAPIService(),
        roomService: PreviewRoomService()
    )
    previewVM.selectedTransport = .publicTransit
    previewVM.selectedDuration = .oneNightTwoDays
    previewVM.selectedPartySize = .duo
    previewVM.selectedRelationship = .coupleDate
    previewVM.regionSelectionMode = .random
    previewVM.selectedRegion = PilotRegion.fallbackSeedRegions[0]

    return NavigationStack {
        TravelSetupView(viewModel: previewVM)
    }
}

#Preview("진행 중인 여행 이어하기 배너") {
    let previewStore = ActiveRoomStore.preview(
        activeRoom: ActiveRoomRecord(
            roomId: UUID(),
            inviteCode: "SEOUL1",
            regionName: "서촌·부암동",
            regionSlug: "seochon-buamdong",
            nickname: "정우",
            isHost: true,
            connectionMode: .mockLocal,
            savedAt: Date()
        )
    )
    NavigationStack {
        TravelSetupView(
            viewModel: TravelSetupViewModel(
                regionService: PreviewRegionAPIService(),
                routeService: PreviewRouteAPIService(),
                roomService: PreviewRoomService(),
                activeRoomStore: previewStore
            )
        )
    }
}

#Preview("다크 모드 · 직접 권역 선택") {
    let previewVM = TravelSetupViewModel(
        regionService: PreviewRegionAPIService(),
        routeService: PreviewRouteAPIService(),
        roomService: PreviewRoomService()
    )
    previewVM.selectedTransport = .walking
    previewVM.selectedDuration = .dayTrip
    previewVM.selectedPartySize = .solo
    previewVM.selectedRelationship = .soloPhotoWalk
    previewVM.regionSelectionMode = .manual
    previewVM.selectedRegion = PilotRegion.fallbackSeedRegions[0]

    return NavigationStack {
        TravelSetupView(viewModel: previewVM)
    }
    .preferredColorScheme(.dark)
}

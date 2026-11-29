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
            VStack(spacing: 24) {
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
                roomService: viewModel.roomService
            )
        }
        .navigationDestination(item: $viewModel.joinedRoomSession) { session in
            MissionBoardView(
                session: session,
                roomService: viewModel.roomService
            )
        }
        .sheet(item: $joinSheetRequest) { request in
            JoinRoomSheet(
                prefilledCode: request.prefilledCode,
                roomService: viewModel.roomService,
                onJoined: { session in
                    viewModel.joinedRoomSession = session
                }
            )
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

import SwiftUI

struct TravelSetupView: View {
    @State private var viewModel: TravelSetupViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    init(viewModel: TravelSetupViewModel = TravelSetupViewModel()) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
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
                routeService: viewModel.routeService
            )
        }
        .task {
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

// MARK: - Xcode Previews (자체 Mock 데이터 사용, 네트워크 의존 없음)

#Preview("초기 화면 (라이트)") {
    NavigationStack {
        TravelSetupView(
            viewModel: TravelSetupViewModel(
                regionService: PreviewRegionAPIService(),
                routeService: PreviewRouteAPIService()
            )
        )
    }
}

#Preview("선택 완료 상태") {
    let previewVM = TravelSetupViewModel(
        regionService: PreviewRegionAPIService(),
        routeService: PreviewRouteAPIService()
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
        routeService: PreviewRouteAPIService()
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

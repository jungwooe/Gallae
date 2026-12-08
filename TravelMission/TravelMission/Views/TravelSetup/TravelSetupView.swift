import SwiftUI

private struct JoinRoomSheetRequest: Identifiable {
    let id = UUID()
    let prefilledCode: String?
}

private struct FocusedCardPresentation: Identifiable {
    let candidate: DestinationCardCandidate
    let cardIndex: Int

    var id: String { candidate.id }
}

struct TravelSetupView: View {
    @State private var viewModel: TravelSetupViewModel
    @State private var joinSheetRequest: JoinRoomSheetRequest?
    @State private var focusedCard: FocusedCardPresentation?
    @State private var autoAdvanceTask: Task<Void, Never>?
    @Binding var pendingInviteCode: String?
    private let onReplayOnboarding: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    init(
        viewModel: TravelSetupViewModel = TravelSetupViewModel(),
        pendingInviteCode: Binding<String?> = .constant(nil),
        onReplayOnboarding: (() -> Void)? = nil
    ) {
        _viewModel = State(initialValue: viewModel)
        _pendingInviteCode = pendingInviteCode
        self.onReplayOnboarding = onReplayOnboarding
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 22) {
                        // 진행 중인 여행 자동 복원 배너 (1단계 최상단 노출)
                        if viewModel.currentStep == .transport, let activeRoom = viewModel.activeRoom {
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

                        // 단계별 질문 헤더 + 이전 선택 요약 칩
                        WizardStepHeaderView(
                            step: viewModel.currentStep,
                            previousChips: viewModel.previousStepChips,
                            onSelectChip: { targetStep in
                                cancelPendingAutoAdvance()
                                haptics.playSelectionTick()
                                withAnimation(stepTransitionAnimation) {
                                    viewModel.moveToStep(targetStep)
                                }
                            }
                        )

                        // 1화면 1선택 본문 영역 (방향성 슬라이드 전환)
                        currentStepContent(viewportHeight: geo.size.height)
                            .id(viewModel.currentStep)
                            .transition(stepTransition)

                        // 1단계 하단: 동행자 초대 코드 합류 진입 카드
                        if viewModel.currentStep == .transport {
                            JoinRoomEntryBannerButton {
                                cancelPendingAutoAdvance()
                                haptics.playSelectionTick()
                                joinSheetRequest = JoinRoomSheetRequest(prefilledCode: nil)
                            }
                            .padding(.top, 6)

                            #if DEBUG
                            if let onReplayOnboarding {
                                DebugOnboardingReplayCard(
                                    onReplay: {
                                        cancelPendingAutoAdvance()
                                        haptics.playSelectionTick()
                                        onReplayOnboarding()
                                    }
                                )
                            }
                            #endif
                        }
                    }
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                    .animation(drawerAnimation, value: viewModel.activeRoom)
                }
                .clipped()
            }
            .safeAreaInset(edge: .bottom) {
                TravelSetupWizardBottomBar(
                    currentStep: viewModel.currentStep,
                    canGoBack: viewModel.canGoBack,
                    canAdvanceExistingSelection: viewModel.currentStep != .destination && viewModel.hasSelectionForCurrentStep,
                    showsConfirmButton: showsConfirmButtonInBottomBar,
                    isConfirmEnabled: viewModel.isReadyToStart,
                    confirmButtonTitle: confirmButtonTitle,
                    isLoadingRoute: viewModel.isRecommendingRoute,
                    onBack: handleGoBack,
                    onNext: handleManualAdvance,
                    onConfirm: {
                        haptics.playSuccessConfirm()
                        Task {
                            await viewModel.requestRecommendedRoute()
                        }
                    }
                )
            }

            // 3D 플립 & 확대 오버레이 (여행지 카드 탭 시 화면 전체 딤 + 최상단 승격)
            if let presentation = focusedCard {
                ExpandedDestinationCardOverlay(
                    candidate: presentation.candidate,
                    cardIndex: presentation.cardIndex,
                    isCreatingCourse: viewModel.isRecommendingRoute,
                    onDismissComplete: {
                        focusedCard = nil
                    },
                    onCreateCourse: { candidate in
                        haptics.playSuccessConfirm()
                        Task {
                            await viewModel.createCourseFromCard(candidate)
                            focusedCard = nil
                        }
                    }
                )
                .zIndex(100)
            }
        }
        .navigationTitle("여행 준비")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    cancelPendingAutoAdvance()
                    haptics.playSelectionTick()
                    joinSheetRequest = JoinRoomSheetRequest(prefilledCode: nil)
                } label: {
                    Label("방 입장", systemImage: "qrcode.viewfinder")
                        .labelStyle(.iconOnly)
                }
                .accessibilityLabel("초대 코드로 방 입장하기")
            }

            if viewModel.completedStepCount > 0 || viewModel.currentStep != .transport {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("처음부터") {
                        cancelPendingAutoAdvance()
                        haptics.playSelectionTick()
                        withAnimation(stepTransitionAnimation) {
                            viewModel.resetAll()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                }
            }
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
                routeService: viewModel.routeService,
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
        .onDisappear {
            cancelPendingAutoAdvance()
        }
        .task(id: viewModel.destinationQuery) {
            let trimmed = viewModel.destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                await viewModel.performDestinationSearch()
                return
            }
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            await viewModel.performDestinationSearch()
        }
        .task {
            if let incoming = pendingInviteCode, !incoming.isEmpty {
                joinSheetRequest = JoinRoomSheetRequest(prefilledCode: incoming)
                pendingInviteCode = nil
            }
            await viewModel.loadRegionsIfNeeded()
        }
    }

    // MARK: - 단계별 1화면 1선택 콘텐츠 라우팅

    @ViewBuilder
    private func currentStepContent(viewportHeight: CGFloat) -> some View {
        switch viewModel.currentStep {
        case .transport:
            TransportStepView(
                selectedTransport: viewModel.selectedTransport,
                onSelect: { mode in
                    haptics.playSelectionTick()
                    withAnimation(selectionAnimation) {
                        viewModel.selectedTransport = mode
                    }
                    scheduleAutoAdvance(to: .duration)
                }
            )

        case .duration:
            DurationStepView(
                selectedDuration: viewModel.selectedDuration,
                onSelect: { duration in
                    haptics.playSelectionTick()
                    withAnimation(selectionAnimation) {
                        viewModel.selectedDuration = duration
                    }
                    scheduleAutoAdvance(to: .partySize)
                }
            )

        case .partySize:
            PartySizeStepView(
                selectedPartySize: viewModel.selectedPartySize,
                onSelect: { size in
                    haptics.playDrawerExpand()
                    withAnimation(selectionAnimation) {
                        viewModel.selectedPartySize = size
                    }
                    scheduleAutoAdvance(to: .relationship)
                }
            )

        case .relationship:
            RelationshipStepView(
                partySize: viewModel.effectivePartySize,
                selectedRelationship: viewModel.selectedRelationship,
                availableRelationships: viewModel.availableRelationships.isEmpty
                    ? viewModel.effectivePartySize.availableRelationships
                    : viewModel.availableRelationships,
                onSelect: { relationship in
                    haptics.playSelectionTick()
                    withAnimation(selectionAnimation) {
                        viewModel.selectedRelationship = relationship
                    }
                    scheduleAutoAdvance(to: .destination, refreshCandidates: true)
                }
            )

        case .destination:
            DestinationSectionView(
                mode: viewModel.regionSelectionMode,
                selectedRegion: viewModel.selectedRegion,
                dataSourceState: viewModel.dataSourceState,
                randomCandidates: viewModel.randomCandidates,
                randomCandidatesDataSource: viewModel.randomCandidatesDataSource,
                isLoadingRandomCandidates: viewModel.isLoadingRandomCandidates,
                randomRollCount: viewModel.randomRollCount,
                destinationQuery: $viewModel.destinationQuery,
                searchMatchedCards: viewModel.searchMatchedCards,
                suggestedKeywords: viewModel.suggestedKeywords,
                searchGuidanceMessage: viewModel.searchGuidanceMessage,
                isSearchingDestination: viewModel.isSearchingDestination,
                availableViewportHeight: viewportHeight,
                onSelectMode: { mode in
                    haptics.playSelectionTick()
                    withAnimation(selectionAnimation) {
                        viewModel.selectRegionMode(mode)
                    }
                },
                onShuffleCards: {
                    haptics.playRandomRoll()
                    Task {
                        await viewModel.loadRandomCandidates(excludeCurrent: true)
                    }
                },
                onTapCard: { candidate in
                    let idx = (viewModel.randomCandidates.firstIndex(where: { $0.id == candidate.id }) ?? 0) + 1
                    focusedCard = FocusedCardPresentation(candidate: candidate, cardIndex: idx)
                },
                onSearchSubmit: {
                    Task {
                        await viewModel.performDestinationSearch(autoSelectIfSingle: true)
                    }
                },
                onClearQuery: {
                    haptics.playSelectionTick()
                    withAnimation(selectionAnimation) {
                        viewModel.clearDestinationQuery()
                    }
                },
                onSelectQuickKeyword: { keyword in
                    haptics.playSelectionTick()
                    Task {
                        await viewModel.selectQuickKeyword(keyword)
                    }
                },
                onSelectMatchedCard: { candidate in
                    haptics.playSelectionTick()
                    withAnimation(selectionAnimation) {
                        viewModel.selectMatchedCandidate(candidate)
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
    }

    // MARK: - 위저드 전환 액션 및 애니메이션

    private var showsConfirmButtonInBottomBar: Bool {
        guard viewModel.currentStep == .destination else { return false }
        return viewModel.regionSelectionMode == .manual || viewModel.selectedRegion != nil
    }

    private var confirmButtonTitle: String {
        if let region = viewModel.selectedRegion {
            return "\(region.name) 코스 만들기"
        }
        return "여행지를 선택해 주세요"
    }

    private func scheduleAutoAdvance(to target: TravelSetupStep, refreshCandidates: Bool = false) {
        cancelPendingAutoAdvance()
        let delayMs: UInt64 = reduceMotion ? 90 : 175
        autoAdvanceTask = Task {
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled else { return }
            withAnimation(stepTransitionAnimation) {
                viewModel.moveToStep(target)
            }
            if refreshCandidates {
                await viewModel.loadRandomCandidates(excludeCurrent: false)
            }
        }
    }

    private func handleGoBack() {
        cancelPendingAutoAdvance()
        haptics.playSelectionTick()
        withAnimation(stepTransitionAnimation) {
            viewModel.goToPreviousStep()
        }
    }

    private func handleManualAdvance() {
        cancelPendingAutoAdvance()
        haptics.playSelectionTick()
        let movingToDestination = viewModel.currentStep.next == .destination
        withAnimation(stepTransitionAnimation) {
            viewModel.goToNextStep()
        }
        if movingToDestination {
            Task {
                await viewModel.loadRandomCandidates(excludeCurrent: false)
            }
        }
    }

    private func cancelPendingAutoAdvance() {
        autoAdvanceTask?.cancel()
        autoAdvanceTask = nil
    }

    private var stepTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        if viewModel.isNavigatingForward {
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        }
        return .asymmetric(
            insertion: .move(edge: .leading).combined(with: .opacity),
            removal: .move(edge: .trailing).combined(with: .opacity)
        )
    }

    private var stepTransitionAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.16)
            : .spring(response: 0.42, dampingFraction: 0.84)
    }

    private var selectionAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.14)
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

                        if record.isHostProxyMode {
                            Text("대표 기록 모드")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.indigo)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.indigo.opacity(0.12), in: Capsule())
                        } else {
                            Text(record.inviteCode)
                                .font(.caption.weight(.bold))
                                .fontDesign(.monospaced)
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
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

// MARK: - [초대 코드로 방 입장하기] 진입 카드 버튼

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

// MARK: - DEBUG 전용 [온보딩 다시 보기] 테스트 카드 (Release 빌드 자동 제외)

#if DEBUG
private struct DebugOnboardingReplayCard: View {
    let onReplay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text("DEBUG")
                .font(.caption2.weight(.black))
                .fontDesign(.monospaced)
                .foregroundStyle(.orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.16), in: Capsule())

            Text("첫 실행 온보딩 시뮬레이터 확인")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Button(action: onReplay) {
                Label("온보딩 다시 보기", systemImage: "sparkles.rectangle.stack")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.tactileSelection)
            .accessibilityLabel("첫 실행 온보딩 다시 보기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.9)
        }
    }
}
#endif

// MARK: - Xcode Previews (자체 Mock 데이터 사용, 네트워크 의존 없음)

#Preview("1단계: 이동수단 (라이트)") {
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

#Preview("2단계: 여행 기간") {
    let previewVM = TravelSetupViewModel(
        regionService: PreviewRegionAPIService(),
        routeService: PreviewRouteAPIService(),
        roomService: PreviewRoomService()
    )
    previewVM.selectedTransport = .publicTransit
    previewVM.currentStep = .duration

    return NavigationStack {
        TravelSetupView(viewModel: previewVM)
    }
}

#Preview("5단계: 여행지 실제 사진 카드 덱") {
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
    previewVM.currentStep = .destination

    return NavigationStack {
        TravelSetupView(viewModel: previewVM)
    }
}

#Preview("5단계: 직접 입력 (다크)") {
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
    previewVM.currentStep = .destination

    return NavigationStack {
        TravelSetupView(viewModel: previewVM)
    }
    .preferredColorScheme(.dark)
}

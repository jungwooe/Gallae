import SwiftUI

struct RouteRecommendationView: View {
    @State private var viewModel: RouteRecommendationViewModel
    @State private var sheetDetent: RouteSheetDetent = .half
    @State private var detailTarget: PlaceDetailSheetTarget?
    @State private var mapDestination: MapNavigationDestination?
    @AppStorage("travelMission.memberNickname") private var savedNickname: String = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let onReturnHome: (() -> Void)?

    init(
        initialRoute: RoutePlan,
        routeService: any RoutePlanning = RouteAPIService(),
        roomService: any RoomServicing = CompanionRoomService.shared,
        onReturnHome: (() -> Void)? = nil
    ) {
        self.onReturnHome = onReturnHome
        _viewModel = State(
            initialValue: RouteRecommendationViewModel(
                initialRoute: initialRoute,
                routeService: routeService,
                roomService: roomService
            )
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let currentDay = viewModel.currentDay

            ZStack(alignment: .bottom) {
                // 상단 전체 Apple MapKit (선택된 일차의 번호 마커 + Polyline 실시간 갱신)
                RouteMapView(
                    stops: currentDay.stops,
                    polylineCoordinates: currentDay.polylineCoordinates,
                    selectedPlaceID: viewModel.selectedPlaceID,
                    cameraFitTrigger: viewModel.cameraFitTrigger,
                    sheetHeightFraction: sheetDetent.heightFraction,
                    onSelectStop: { stop in
                        withAnimation(selectionSpring) {
                            viewModel.selectStop(stop)
                        }
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                // 우상단 전체 동선 보기 버튼 + 교체 토스트
                VStack {
                    HStack {
                        Spacer()

                        Button {
                            viewModel.recenterMap()
                        } label: {
                            Image(systemName: "scope")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .background(.regularMaterial, in: Circle())
                                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("현재 일차 동선 한눈에 보기")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if let notice = viewModel.lastSwapNotice {
                        SwapResultToast(
                            notice: notice,
                            onUndo: {
                                withAnimation(swapSpring) {
                                    viewModel.undoLastSwap()
                                }
                            }
                        )
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .top).combined(with: .opacity)
                        )
                    } else if let feedback = viewModel.swapFeedbackMessage {
                        SwapFeedbackToast(message: feedback)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .move(edge: .top).combined(with: .opacity)
                            )
                    }

                    Spacer()
                }
                .animation(swapSpring, value: viewModel.lastSwapNotice)
                .animation(swapSpring, value: viewModel.swapFeedbackMessage)

                // 드래그 시트 (헤더 + 일차 전환 칩 + 출발 시간 선택 + 타임라인 리스트)
                DraggableRouteSheet(
                    route: viewModel.route,
                    currentDay: currentDay,
                    selectedDayIndex: viewModel.selectedDayIndex,
                    selectedPlaceID: viewModel.selectedPlaceID,
                    selectedStartTime: viewModel.selectedStartTime,
                    isUpdatingStartTime: viewModel.isUpdatingStartTime,
                    swappingStopIndex: viewModel.swappingStopIndex,
                    isRerollingRoute: viewModel.isRerollingRoute,
                    courseBadge: viewModel.courseBadge,
                    detent: $sheetDetent,
                    containerHeight: geometry.size.height,
                    onSelectDay: { dayIndex in
                        withAnimation(selectionSpring) {
                            viewModel.selectDay(at: dayIndex)
                        }
                    },
                    onSelectStartTime: { newStartTime in
                        viewModel.selectStartTime(newStartTime)
                    },
                    onSelectStop: { stop in
                        withAnimation(selectionSpring) {
                            viewModel.selectStop(stop)
                        }
                    },
                    onOpenDetail: { index, stop in
                        HapticsManager.shared.playSelectionTick()
                        detailTarget = PlaceDetailSheetTarget(
                            stopIndex: index,
                            stop: stop,
                            transport: viewModel.route.transport
                        )
                    },
                    onNavigateStop: { stop in
                        HapticsManager.shared.playSelectionTick()
                        mapDestination = MapNavigationDestination(
                            place: stop.place,
                            transport: viewModel.route.transport
                        )
                    },
                    onSwapStop: { index in
                        Task {
                            await viewModel.swapStop(at: index)
                        }
                    },
                    onRerollRoute: {
                        Task {
                            await viewModel.rerollRoute()
                        }
                    }
                )
            }
            .animation(swapSpring, value: currentDay.id)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            RouteStartTripBottomBar(
                isCreatingRoom: viewModel.isCreatingRoom,
                isDisabled: viewModel.isCreatingRoom
                    || viewModel.swappingStopIndex != nil
                    || viewModel.isRerollingRoute
                    || viewModel.isUpdatingStartTime,
                onStartTrip: {
                    HapticsManager.shared.playSelectionTick()
                    Task {
                        await viewModel.startTripAndCreateRoom(hostNickname: savedNickname)
                    }
                }
            )
        }
        .navigationTitle(viewModel.route.totalDays > 1 ? "AI 추천 동선 · \(viewModel.route.totalDays)일" : "AI 추천 동선")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(
                    item: viewModel.shareText,
                    subject: Text(viewModel.shareSubject),
                    preview: SharePreview(viewModel.shareSubject)
                ) {
                    Label("코스 공유", systemImage: "square.and.arrow.up")
                }
                .disabled(viewModel.currentDay.stops.isEmpty || viewModel.isRerollingRoute || viewModel.isUpdatingStartTime)
                .accessibilityLabel("확정 전 추천 코스 텍스트 공유하기")

                Button {
                    Task {
                        await viewModel.rerollRoute()
                    }
                } label: {
                    if viewModel.isRerollingRoute {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("새 코스", systemImage: "shuffle")
                    }
                }
                .disabled(viewModel.isRerollingRoute || viewModel.swappingStopIndex != nil || viewModel.isUpdatingStartTime)
                .accessibilityLabel("같은 권역에서 새로운 코스 다시 추천받기")
            }
        }
        .onDisappear {
            viewModel.cancelPendingTasks()
        }
        .sheet(item: $detailTarget) { target in
            PlaceDetailSheet(
                stop: target.stop,
                transport: target.transport,
                isSwapping: viewModel.swappingStopIndex != nil,
                onSwap: {
                    Task {
                        await viewModel.swapStop(at: target.stopIndex)
                    }
                }
            )
        }
        .sheet(item: $viewModel.inviteSheetSession) { session in
            RoomInviteSheet(
                session: session,
                primaryActionTitle: "실시간 미션 보드 입장하기",
                onPrimaryAction: {
                    viewModel.enterMissionBoard(session: session)
                },
                onHostProxyAction: viewModel.supportsHostProxyMode ? {
                    viewModel.enterMissionBoardInHostProxyMode(session: session)
                } : nil
            )
        }
        .navigationDestination(item: $viewModel.activeRoomSession) { session in
            MissionBoardView(
                session: session,
                roomService: viewModel.roomService,
                routeService: viewModel.routeService,
                onExitRoom: {
                    viewModel.activeRoomSession = nil
                    onReturnHome?()
                }
            )
        }
        .mapNavigationDialog(destination: $mapDestination)
        .alert("동행자 방 생성 실패", item: $viewModel.roomCreationErrorMessage) { _ in
            Button("다시 시도") {
                Task {
                    await viewModel.startTripAndCreateRoom(hostNickname: savedNickname)
                }
            }
            Button("닫기", role: .cancel) {}
        } message: { errorMessage in
            Text(errorMessage)
        }
    }

    private var selectionSpring: Animation {
        reduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.34, dampingFraction: 0.78)
    }

    private var swapSpring: Animation {
        reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.40, dampingFraction: 0.78)
    }
}

// MARK: - 교체 완료 피드백 토스트

private struct SwapResultToast: View {
    let notice: SwapToastNotice
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(notice.previousName) → \(notice.newName)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(notice.detourDescription)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("되돌리기", action: onUndo)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 680)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
    }
}

private struct SwapFeedbackToast: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 680)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
    }
}

// MARK: - Xcode Previews

#Preview("2박 3일 대중교통 (라이트)") {
    NavigationStack {
        RouteRecommendationView(
            initialRoute: LocalRouteFallbackPlanner.previewSampleRoute(
                transport: .publicTransit,
                duration: .twoNightsThreeDays,
                partySize: .duo,
                relationship: .coupleDate
            ),
            routeService: PreviewRouteAPIService(),
            roomService: PreviewRoomService()
        )
    }
}

#Preview("다크 모드 · 1박 2일 자동차") {
    NavigationStack {
        RouteRecommendationView(
            initialRoute: LocalRouteFallbackPlanner.previewSampleRoute(
                transport: .car,
                duration: .oneNightTwoDays,
                partySize: .smallGroup,
                relationship: .familyTrip
            ),
            routeService: PreviewRouteAPIService(),
            roomService: PreviewRoomService()
        )
    }
    .preferredColorScheme(.dark)
}

import Foundation
import Observation

struct SwapToastNotice: Identifiable, Equatable {
    let id = UUID()
    let dayIndex: Int
    let previousName: String
    let newName: String
    let detourDescription: String
    let previousRoute: RoutePlan
}

@Observable
final class RouteRecommendationViewModel {
    private(set) var route: RoutePlan
    var selectedDayIndex: Int = 0
    var selectedPlaceID: String?
    private(set) var selectedStartTime: String
    private(set) var isUpdatingStartTime: Bool = false
    private(set) var swappingStopIndex: Int?
    private(set) var isRerollingRoute: Bool = false
    private(set) var lastSwapNotice: SwapToastNotice?
    private(set) var swapFeedbackMessage: String?
    private(set) var cameraFitTrigger: Int = 0
    private(set) var isCreatingRoom: Bool = false
    var inviteSheetSession: RoomSession?
    var activeRoomSession: RoomSession?
    var roomCreationErrorMessage: String?

    private var excludedPlaceIDsByDay: [Int: Set<String>] = [:]
    let routeService: any RoutePlanning
    let roomService: any RoomServicing
    private let activeRoomStore: ActiveRoomStore
    private let haptics = HapticsManager.shared
    private var startTimeRecalcTask: Task<Void, Never>?
    private var startTimeRequestGeneration: Int = 0
    private var dismissToastTask: Task<Void, Never>?
    private var dismissFeedbackTask: Task<Void, Never>?

    init(
        initialRoute: RoutePlan,
        initialStartTime: String? = nil,
        routeService: any RoutePlanning = RouteAPIService(),
        roomService: any RoomServicing = CompanionRoomService.shared,
        activeRoomStore: ActiveRoomStore = .shared
    ) {
        self.route = initialRoute
        self.selectedDayIndex = 0
        self.selectedPlaceID = initialRoute.days.first?.stops.first?.place.id
        let detectedStart = initialStartTime ?? initialRoute.days.first?.stops.first?.arrivalTime
        if let detectedStart, RouteStartTimePreset.isValidStartTime(detectedStart) {
            self.selectedStartTime = detectedStart
        } else {
            self.selectedStartTime = RouteStartTimePreset.defaultValue
        }
        self.routeService = routeService
        self.roomService = roomService
        self.activeRoomStore = activeRoomStore
    }

    var currentDay: DayRoute {
        if route.days.indices.contains(selectedDayIndex) {
            return route.days[selectedDayIndex]
        }
        return route.days[0]
    }

    var isLiveOptimized: Bool {
        currentDay.isLiveOptimized
    }

    var courseBadge: RouteCourseBadgeKind {
        currentDay.courseBadge
    }

    var shareText: String {
        RouteShareFormatter.format(route: route, startTime: selectedStartTime)
    }

    var shareSubject: String {
        RouteShareFormatter.shareSubject(for: route)
    }

    /// 2인 이상 여행에서만 '방장 대표 기록 모드' 보조 진입 옵션을 제공합니다.
    var supportsHostProxyMode: Bool {
        route.partySize.isMultiPerson
    }

    func selectDay(at index: Int) {
        guard route.days.indices.contains(index), index != selectedDayIndex else { return }
        selectedDayIndex = index
        selectedPlaceID = route.days[index].stops.first?.place.id
        cameraFitTrigger += 1
        haptics.playSelectionTick()
    }

    func selectStop(_ stop: RouteStopItem) {
        selectedPlaceID = stop.place.id
        haptics.playSelectionTick()
    }

    func recenterMap() {
        haptics.playSelectionTick()
        cameraFitTrigger += 1
    }

    func selectStartTime(_ newStartTime: String) {
        let normalized = newStartTime.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RouteStartTimePreset.isValidStartTime(normalized), normalized != selectedStartTime else {
            return
        }

        selectedStartTime = normalized
        haptics.playSelectionTick()

        // 연속 변경 시 이전 비동기 추천 Task 즉시 취소 -> 최신 선택 결과만 반영
        startTimeRecalcTask?.cancel()
        startTimeRequestGeneration += 1
        let generation = startTimeRequestGeneration
        isUpdatingStartTime = true

        let configuration = makeCurrentConfiguration()
        startTimeRecalcTask = Task { [weak self] in
            guard let self else { return }
            do {
                let refreshed = try await self.routeService.recommendRoute(
                    for: configuration,
                    startTime: normalized
                )
                guard !Task.isCancelled, generation == self.startTimeRequestGeneration else { return }

                self.route = refreshed
                self.selectedDayIndex = min(self.selectedDayIndex, max(0, refreshed.days.count - 1))
                self.selectedPlaceID = self.currentDay.stops.first?.place.id
                self.excludedPlaceIDsByDay = [:]
                self.lastSwapNotice = nil
                self.cameraFitTrigger += 1
                self.isUpdatingStartTime = false
                self.haptics.playSuccessConfirm()
            } catch is CancellationError {
                if generation == self.startTimeRequestGeneration {
                    self.isUpdatingStartTime = false
                }
            } catch {
                guard !Task.isCancelled, generation == self.startTimeRequestGeneration else { return }
                self.isUpdatingStartTime = false
                self.haptics.playErrorShake()
                self.showFeedbackMessage("출발 시간 변경을 반영하지 못했어요. 잠시 후 다시 시도해 주세요.")
            }
        }
    }

    /// 테스트에서 현재 진행 중인 출발 시간 재계산 작업 완료를 대기할 때 사용
    func waitForPendingStartTimeUpdate() async {
        await startTimeRecalcTask?.value
    }

    func cancelPendingTasks() {
        startTimeRecalcTask?.cancel()
        dismissToastTask?.cancel()
        dismissFeedbackTask?.cancel()
    }

    func rerollRoute() async {
        guard !isRerollingRoute, swappingStopIndex == nil else { return }
        startTimeRecalcTask?.cancel()
        isUpdatingStartTime = false
        isRerollingRoute = true
        defer { isRerollingRoute = false }

        haptics.playRandomRoll()

        let configuration = makeCurrentConfiguration()

        do {
            let refreshed = try await routeService.recommendRoute(
                for: configuration,
                startTime: selectedStartTime
            )
            route = refreshed
            selectedDayIndex = min(selectedDayIndex, max(0, refreshed.days.count - 1))
            selectedPlaceID = currentDay.stops.first?.place.id
            excludedPlaceIDsByDay = [:]
            lastSwapNotice = nil
            cameraFitTrigger += 1
            haptics.playSuccessConfirm()
            showFeedbackMessage("같은 권역의 새로운 동선 조합으로 다시 추천했어요.")
        } catch is CancellationError {
            return
        } catch {
            haptics.playErrorShake()
            showFeedbackMessage("새 코스를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.")
        }
    }

    private func makeCurrentConfiguration() -> TravelSetupConfiguration {
        let region = PilotRegion.fallbackSeedRegions.first(where: { $0.slug == route.regionSlug })
            ?? PilotRegion(
                id: 0,
                slug: route.regionSlug,
                name: route.regionName,
                nameEn: route.regionSlug,
                city: route.regionSlug.hasPrefix("gyeonggi-") ? "경기도" : "서울특별시",
                districts: [],
                summary: "",
                tags: [],
                center: RegionCoordinates(
                    lat: route.days.first?.stops.first?.place.lat ?? 37.5796,
                    lng: route.days.first?.stops.first?.place.lng ?? 126.9700
                ),
                isPilot: false
            )
        let relationship = CompanionRelationship(rawValue: route.relationship)
            ?? route.partySize.availableRelationships.first
            ?? .coupleDate

        return TravelSetupConfiguration(
            transport: route.transport,
            duration: route.duration,
            partySize: route.partySize,
            relationship: relationship,
            regionSelectionMode: .manual,
            region: region
        )
    }

    func swapStop(at index: Int) async {
        let dayIndex = selectedDayIndex
        let day = currentDay
        guard swappingStopIndex == nil, !isRerollingRoute, !isUpdatingStartTime, day.stops.indices.contains(index) else { return }

        let previousRoute = route
        let targetPlace = day.stops[index].place

        swappingStopIndex = index
        haptics.playRandomRoll()

        var excluded = excludedPlaceIDsByDay[dayIndex, default: []]
        excluded.insert(targetPlace.id)
        excludedPlaceIDsByDay[dayIndex] = excluded

        do {
            let result = try await routeService.swapPlace(
                in: day,
                routeMeta: route,
                targetIndex: index,
                excludedPlaceIDs: Array(excluded)
            )
            route = route.replacingDay(at: dayIndex, with: result.updatedDay)
            selectedPlaceID = result.replacement.id
            cameraFitTrigger += 1
            haptics.playSuccessConfirm()

            let detourText = result.candidates.first?.reason ?? "동선 최적화 완료"
            showToast(
                SwapToastNotice(
                    dayIndex: dayIndex,
                    previousName: targetPlace.name,
                    newName: result.replacement.name,
                    detourDescription: detourText,
                    previousRoute: previousRoute
                )
            )
        } catch {
            haptics.playErrorShake()
            showFeedbackMessage("이동수단 제약을 지키는 추가 대체 장소를 찾지 못했어요.")
        }

        swappingStopIndex = nil
    }

    func undoLastSwap() {
        guard let notice = lastSwapNotice else { return }
        dismissToastTask?.cancel()
        haptics.playSelectionTick()
        route = notice.previousRoute
        selectedDayIndex = notice.dayIndex
        lastSwapNotice = nil
        cameraFitTrigger += 1
    }

    func startTripAndCreateRoom(hostNickname: String) async {
        guard !isCreatingRoom else { return }
        isCreatingRoom = true
        defer { isCreatingRoom = false }

        let resolvedName = hostNickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "여행장"
            : hostNickname.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let session = try await roomService.createRoom(from: route, hostNickname: resolvedName)
            activeRoomStore.save(session: session)
            haptics.playSuccessConfirm()
            inviteSheetSession = session
        } catch {
            print("[Supabase] 방 생성 실패: \(error.localizedDescription)")
            let mapped = AppErrorMapper.map(error, context: "동행자 방 생성")
            roomCreationErrorMessage = mapped.message
            haptics.playErrorShake()
        }
    }

    func enterMissionBoard(session: RoomSession) {
        activeRoomStore.save(session: session)
        activeRoomSession = session
    }

    /// 동행자가 앱을 설치하지 않은 경우 6자리 코드·QR 대기를 건너뛰고 방장 대표 기록 모드로 즉시 진입합니다.
    func enterMissionBoardInHostProxyMode(session: RoomSession) {
        let proxySession = session.withHostProxyMode(true)
        inviteSheetSession = nil
        activeRoomStore.save(session: proxySession)
        activeRoomSession = proxySession
    }

    private func showToast(_ notice: SwapToastNotice) {
        dismissToastTask?.cancel()
        swapFeedbackMessage = nil
        lastSwapNotice = notice
        dismissToastTask = Task {
            try? await Task.sleep(for: .seconds(4.2))
            guard !Task.isCancelled else { return }
            if lastSwapNotice?.id == notice.id {
                lastSwapNotice = nil
            }
        }
    }

    private func showFeedbackMessage(_ message: String) {
        dismissFeedbackTask?.cancel()
        lastSwapNotice = nil
        swapFeedbackMessage = message
        dismissFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            if swapFeedbackMessage == message {
                swapFeedbackMessage = nil
            }
        }
    }
}

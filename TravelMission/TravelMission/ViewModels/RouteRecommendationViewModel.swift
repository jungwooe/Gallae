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
    private(set) var swappingStopIndex: Int?
    private(set) var lastSwapNotice: SwapToastNotice?
    private(set) var cameraFitTrigger: Int = 0
    private(set) var isCreatingRoom: Bool = false
    var inviteSheetSession: RoomSession?
    var activeRoomSession: RoomSession?
    var roomCreationErrorMessage: String?

    private var excludedPlaceIDsByDay: [Int: Set<String>] = [:]
    private let routeService: any RoutePlanning
    let roomService: any RoomServicing
    private let haptics = HapticsManager.shared
    private var dismissToastTask: Task<Void, Never>?

    init(
        initialRoute: RoutePlan,
        routeService: any RoutePlanning = RouteAPIService(),
        roomService: any RoomServicing = CompanionRoomService.shared
    ) {
        self.route = initialRoute
        self.selectedDayIndex = 0
        self.selectedPlaceID = initialRoute.days.first?.stops.first?.place.id
        self.routeService = routeService
        self.roomService = roomService
    }

    var currentDay: DayRoute {
        if route.days.indices.contains(selectedDayIndex) {
            return route.days[selectedDayIndex]
        }
        return route.days[0]
    }

    var isLiveOptimized: Bool {
        currentDay.solverStatus.contains("ORTOOLS") || currentDay.solverStatus.contains("SWAPPED_MIN_DETOUR")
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

    func swapStop(at index: Int) async {
        let dayIndex = selectedDayIndex
        let day = currentDay
        guard swappingStopIndex == nil, day.stops.indices.contains(index) else { return }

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
            // 이동수단 제약을 만족하는 추가 대체 후보가 없으면 기존 상태 유지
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
        activeRoomSession = session
    }

    private func showToast(_ notice: SwapToastNotice) {
        dismissToastTask?.cancel()
        lastSwapNotice = notice
        dismissToastTask = Task {
            try? await Task.sleep(for: .seconds(4.2))
            guard !Task.isCancelled else { return }
            if lastSwapNotice?.id == notice.id {
                lastSwapNotice = nil
            }
        }
    }
}

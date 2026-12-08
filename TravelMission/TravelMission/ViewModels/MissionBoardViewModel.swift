import Foundation
import Observation

struct RealtimeActivityBanner: Identifiable, Equatable {
    let id = UUID()
    let iconName: String
    let title: String
    let subtitle: String
    let isCompanionEvent: Bool
}

@Observable
final class MissionBoardViewModel {
    private(set) var room: TravelRoom
    let currentMember: RoomMember
    let connectionMode: RoomConnectionMode
    private(set) var isHostProxyMode: Bool

    private(set) var members: [RoomMember]
    private(set) var missions: [RoomMission]
    private(set) var connectionState: RealtimeConnectionState
    var selectedDayNumber: Int
    private(set) var updatingMissionIDs: Set<UUID> = []
    private(set) var swappingMissionIDs: Set<UUID> = []
    private(set) var activityBanner: RealtimeActivityBanner?
    private(set) var celebrationTrigger: Int = 0
    private(set) var companionSyncTrigger: Int = 0
    private(set) var verificationComments: [UUID: String] = [:]
    private(set) var verificationModes: [UUID: MissionVerificationMode] = [:]
    private(set) var softLockPassedMissionIDs: Set<UUID> = []
    private(set) var photoOnlyMissionIDs: Set<UUID> = []
    private(set) var savedPhotoCount: Int = 0
    private(set) var syncErrorInfo: UserFriendlyErrorInfo?

    private var excludedPlaceIDsByDay: [Int: Set<String>] = [:]
    private let roomService: any RoomServicing
    private let routeService: any RoutePlanning
    let mediaStorage: any MissionMediaStoring
    private let activeRoomStore: ActiveRoomStore
    private let haptics = HapticsManager.shared
    private var bannerDismissTask: Task<Void, Never>?
    private var pendingRetryAction: (() async -> Void)?

    init(
        session: RoomSession,
        roomService: any RoomServicing = CompanionRoomService.shared,
        routeService: any RoutePlanning = RouteAPIService(),
        mediaStorage: any MissionMediaStoring = LocalMissionMediaStorage.shared,
        activeRoomStore: ActiveRoomStore = .shared
    ) {
        self.room = session.room
        self.currentMember = session.currentMember
        self.connectionMode = session.connectionMode
        self.isHostProxyMode = session.isHostProxyMode
        self.members = session.members
        self.missions = session.missions.sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
        self.connectionState = session.connectionMode == .mockLocal ? .mockLocal : .connecting
        self.selectedDayNumber = session.room.itinerary.days.first?.dayNumber ?? 1
        self.roomService = roomService
        self.routeService = routeService
        self.mediaStorage = mediaStorage
        self.activeRoomStore = activeRoomStore
    }

    // MARK: - 파생 상태

    var currentSessionSnapshot: RoomSession {
        RoomSession(
            room: room,
            members: members,
            missions: missions,
            currentMember: currentMember,
            connectionMode: connectionMode,
            isHostProxyMode: isHostProxyMode
        )
    }

    func canSwapMission(_ mission: RoomMission) -> Bool {
        mission.isPending
    }

    func setHostProxyMode(_ enabled: Bool) {
        guard isHostProxyMode != enabled else { return }
        isHostProxyMode = enabled
        activeRoomStore.updateSnapshot(from: currentSessionSnapshot)
    }

    var availableDays: [DayRoute] {
        room.itinerary.days
    }

    var selectedDayRoute: DayRoute? {
        room.itinerary.days.first { $0.dayNumber == selectedDayNumber } ?? room.itinerary.days.first
    }

    var missionsForSelectedDay: [RoomMission] {
        missions
            .filter { $0.dayNumber == selectedDayNumber }
            .sorted { $0.stopOrder < $1.stopOrder }
    }

    /// 현재 일차에서 가장 먼저 수행해야 할 대기(`pending`) 미션 ('다음 미션' 히어로 카드 대상)
    var activeMission: RoomMission? {
        missionsForSelectedDay.first(where: \.isPending)
    }

    var selectedDayProgress: RoomMissionProgressSummary {
        RoomMissionProgressSummary.evaluate(missions: missionsForSelectedDay)
    }

    var overallProgress: RoomMissionProgressSummary {
        RoomMissionProgressSummary.evaluate(missions: missions)
    }

    var completedCountForSelectedDay: Int {
        selectedDayProgress.completedCount
    }

    var skippedCountForSelectedDay: Int {
        selectedDayProgress.skippedCount
    }

    var resolvedCountForSelectedDay: Int {
        selectedDayProgress.resolvedCount
    }

    var totalCountForSelectedDay: Int {
        selectedDayProgress.totalCount
    }

    var progressRatioForSelectedDay: Double {
        selectedDayProgress.progressRatio
    }

    var progressPercentageForSelectedDay: Int {
        selectedDayProgress.progressPercentage
    }

    var isSelectedDayCompleted: Bool {
        selectedDayProgress.isFullyResolved
    }

    var overallCompletedCount: Int {
        overallProgress.completedCount
    }

    var overallSkippedCount: Int {
        overallProgress.skippedCount
    }

    var overallPendingCount: Int {
        overallProgress.pendingCount
    }

    var overallResolvedCount: Int {
        overallProgress.resolvedCount
    }

    var overallTotalCount: Int {
        overallProgress.totalCount
    }

    /// 모든 미션이 `completed` 또는 `skipped` 처리되면 여행 종료 및 리캡 진입이 가능합니다.
    var isTripCompleted: Bool {
        overallProgress.isTripCompleted
    }

    var canEnterRecap: Bool {
        overallProgress.canEnterRecap
    }

    var nextUnfinishedDayNumber: Int? {
        for day in availableDays where day.dayNumber != selectedDayNumber {
            let dayMissions = missions.filter { $0.dayNumber == day.dayNumber }
            if dayMissions.contains(where: \.isPending) {
                return day.dayNumber
            }
        }
        return nil
    }

    func stopDetail(for mission: RoomMission) -> RouteStopItem? {
        room.itinerary.days
            .first(where: { $0.dayNumber == mission.dayNumber })?
            .stops
            .first(where: { $0.place.id == mission.placeId })
    }

    func navigationDestination(for mission: RoomMission) -> MapNavigationDestination? {
        if let place = stopDetail(for: mission)?.place ?? RoutePlace.seedPlace(by: mission.placeId) {
            return MapNavigationDestination(place: place, transport: room.itinerary.transport)
        }
        return nil
    }

    func persistActiveRoomState() {
        activeRoomStore.save(session: currentSessionSnapshot)
    }

    func leaveRoom() {
        haptics.playSelectionTick()
        activeRoomStore.clear()
    }

    // MARK: - 일차 전환

    func selectDay(_ dayNumber: Int) {
        guard dayNumber != selectedDayNumber else { return }
        selectedDayNumber = dayNumber
        haptics.playSelectionTick()
    }

    // MARK: - 미션 완료 / 취소 토글

    func toggleMission(_ mission: RoomMission) async {
        guard !updatingMissionIDs.contains(mission.id), !mission.isSkipped else { return }
        let targetCompleted = !mission.isCompleted

        updatingMissionIDs.insert(mission.id)
        defer { updatingMissionIDs.remove(mission.id) }

        // 낙관적 UI 반영 (즉각적인 스프링 + 햅틱 피드백)
        var optimistic = mission
        optimistic.status = targetCompleted ? .completed : .pending
        optimistic.isCompleted = targetCompleted
        optimistic.completedBy = targetCompleted ? currentMember.nickname : nil
        optimistic.completedAt = targetCompleted ? Date() : nil
        optimistic.skipReason = nil
        optimistic.skippedBy = nil
        optimistic.skippedAt = nil
        applyMissionUpdate(optimistic, isRemoteEvent: false)

        if targetCompleted {
            haptics.playMissionComplete()
            celebrationTrigger += 1
        } else {
            haptics.playSelectionTick()
        }

        do {
            let confirmed = try await roomService.updateMissionCompletion(
                mission: mission,
                isCompleted: targetCompleted,
                completedBy: targetCompleted ? currentMember.nickname : nil
            )
            applyMissionUpdate(confirmed, isRemoteEvent: false)
            syncErrorInfo = nil
            pendingRetryAction = nil
        } catch {
            // 실패 시 원복 + 사용자 친화적 한국어 안내 및 재시도 버튼 제공
            applyMissionUpdate(mission, isRemoteEvent: false)
            syncErrorInfo = AppErrorMapper.map(error, context: "미션 상태 동기화")
            pendingRetryAction = { [weak self] in
                await self?.toggleMission(mission)
            }
            haptics.playErrorShake()
        }
    }

    // MARK: - 미션 건너뛰기 (`skipped`) 및 되돌리기 (`pending`)

    func skipMission(_ mission: RoomMission, reason: String?) async {
        guard !updatingMissionIDs.contains(mission.id) else { return }
        let cleanedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedReason = (cleanedReason?.isEmpty == false) ? cleanedReason : nil

        updatingMissionIDs.insert(mission.id)
        defer { updatingMissionIDs.remove(mission.id) }

        let optimistic = mission.markedSkipped(
            reason: resolvedReason,
            skippedBy: currentMember.nickname,
            at: Date()
        )
        applyMissionUpdate(optimistic, isRemoteEvent: false)
        haptics.playSelectionTick()

        let reasonText = resolvedReason.map { "사유: \($0) · " } ?? ""
        showBanner(
            RealtimeActivityBanner(
                iconName: "forward.end.fill",
                title: "\(mission.placeName) 건너뛰기 완료",
                subtitle: "\(reasonText)리캡에서는 자동으로 제외돼요",
                isCompanionEvent: false
            )
        )

        do {
            let confirmed = try await roomService.skipMission(
                roomCode: room.inviteCode,
                mission: mission,
                reason: resolvedReason,
                skippedBy: currentMember.nickname
            )
            applyMissionUpdate(confirmed, isRemoteEvent: false)
            await refreshSavedPhotoCount()
            syncErrorInfo = nil
            pendingRetryAction = nil
        } catch {
            applyMissionUpdate(mission, isRemoteEvent: false)
            syncErrorInfo = AppErrorMapper.map(error, context: "미션 건너뛰기 동기화")
            pendingRetryAction = { [weak self] in
                await self?.skipMission(mission, reason: resolvedReason)
            }
            haptics.playErrorShake()
        }
    }

    func restoreSkippedMission(_ mission: RoomMission) async {
        guard mission.isSkipped, !updatingMissionIDs.contains(mission.id) else { return }

        updatingMissionIDs.insert(mission.id)
        defer { updatingMissionIDs.remove(mission.id) }

        var optimistic = mission
        optimistic.status = .pending
        optimistic.isCompleted = false
        optimistic.completedBy = nil
        optimistic.completedAt = nil
        optimistic.skipReason = nil
        optimistic.skippedBy = nil
        optimistic.skippedAt = nil
        applyMissionUpdate(optimistic, isRemoteEvent: false)
        haptics.playSelectionTick()

        do {
            let confirmed = try await roomService.updateMissionCompletion(
                mission: mission,
                isCompleted: false,
                completedBy: nil
            )
            applyMissionUpdate(confirmed, isRemoteEvent: false)
            syncErrorInfo = nil
            pendingRetryAction = nil
        } catch {
            applyMissionUpdate(mission, isRemoteEvent: false)
            syncErrorInfo = AppErrorMapper.map(error, context: "미션 상태 복구")
            pendingRetryAction = { [weak self] in
                await self?.restoreSkippedMission(mission)
            }
            haptics.playErrorShake()
        }
    }

    // MARK: - 여행 중 대기(`pending`) 스팟 즉시 교체

    func swapMission(_ mission: RoomMission) async {
        guard
            canSwapMission(mission),
            !updatingMissionIDs.contains(mission.id),
            !swappingMissionIDs.contains(mission.id)
        else { return }

        guard
            let dayIndex = room.itinerary.days.firstIndex(where: { $0.dayNumber == mission.dayNumber })
        else {
            syncErrorInfo = UserFriendlyErrorInfo(
                title: "대체 장소를 찾지 못했어요",
                message: "현재 일정 정보를 불러오지 못해 장소를 교체할 수 없어요. 잠시 후 다시 시도해 주세요.",
                isRetryable: false
            )
            haptics.playErrorShake()
            return
        }

        let day = room.itinerary.days[dayIndex]
        guard
            let stopIndex = day.stops.firstIndex(where: { $0.place.id == mission.placeId })
                ?? day.stops.firstIndex(where: { $0.order == mission.stopOrder })
        else {
            syncErrorInfo = UserFriendlyErrorInfo(
                title: "대체 장소를 찾지 못했어요",
                message: "대상 스팟 정보를 찾지 못했어요. 보드를 새로고침한 뒤 다시 시도해 주세요.",
                isRetryable: true
            )
            pendingRetryAction = { [weak self] in
                await self?.refreshLatestRoomState()
            }
            haptics.playErrorShake()
            return
        }

        updatingMissionIDs.insert(mission.id)
        swappingMissionIDs.insert(mission.id)
        defer {
            updatingMissionIDs.remove(mission.id)
            swappingMissionIDs.remove(mission.id)
        }

        haptics.playRandomRoll()

        let previousRoom = room
        var excluded = excludedPlaceIDsByDay[mission.dayNumber, default: []]
        excluded.insert(mission.placeId)
        for existing in missions where existing.dayNumber == mission.dayNumber {
            excluded.insert(existing.placeId)
        }

        do {
            let swapResult = try await routeService.swapPlace(
                in: day,
                routeMeta: room.itinerary,
                targetIndex: stopIndex,
                excludedPlaceIDs: Array(excluded)
            )

            guard
                let replacementStop = swapResult.updatedDay.stops.indices.contains(stopIndex)
                    ? swapResult.updatedDay.stops[stopIndex]
                    : swapResult.updatedDay.stops.first(where: { $0.place.id == swapResult.replacement.id })
            else {
                throw RouteAPIError.noAlternativeFound
            }

            let updatedItinerary = room.itinerary.replacingDay(at: dayIndex, with: swapResult.updatedDay)
            let optimisticMission = mission.replaced(with: replacementStop)

            room = previousRoom.replacingItinerary(updatedItinerary)
            applyMissionUpdate(optimisticMission, isRemoteEvent: false)

            let confirmed = try await roomService.swapMissionPlace(
                mission: mission,
                replacementStop: replacementStop,
                updatedItinerary: updatedItinerary
            )

            excludedPlaceIDsByDay[mission.dayNumber, default: []].insert(mission.placeId)
            verificationComments.removeValue(forKey: mission.id)
            verificationModes.removeValue(forKey: mission.id)
            softLockPassedMissionIDs.remove(mission.id)
            photoOnlyMissionIDs.remove(mission.id)

            applyMissionUpdate(confirmed, isRemoteEvent: false)
            syncErrorInfo = nil
            pendingRetryAction = nil
            haptics.playSuccessConfirm()

            let reasonSubtitle = swapResult.candidates.first?.reason
                ?? "새 장소와 사진 미션으로 즉시 교체되었어요"
            showBanner(
                RealtimeActivityBanner(
                    iconName: "arrow.triangle.2.circlepath.circle.fill",
                    title: "\(mission.placeName) → \(confirmed.placeName)",
                    subtitle: reasonSubtitle,
                    isCompanionEvent: false
                )
            )
        } catch {
            room = previousRoom
            applyMissionUpdate(mission, isRemoteEvent: false)
            syncErrorInfo = AppErrorMapper.map(error, context: "장소 교체")
            pendingRetryAction = { [weak self] in
                await self?.swapMission(mission)
            }
            haptics.playErrorShake()
        }
    }

    // MARK: - GPS + AI 사진 미션 인증 통과 후 실시간 완료 반영 & 추억 사진 저장

    func completeMissionAfterVerification(
        _ mission: RoomMission,
        response: MissionVerifyResponse,
        photo: PreparedMissionPhoto?
    ) async {
        guard response.passed else { return }

        verificationComments[mission.id] = response.comment
        verificationModes[mission.id] = response.verificationMode
        if response.softLockApplied {
            softLockPassedMissionIDs.insert(mission.id)
        }
        if response.verificationMode == .photoOnly {
            photoOnlyMissionIDs.insert(mission.id)
        } else {
            photoOnlyMissionIDs.remove(mission.id)
        }

        // 인증 통과 사진을 스토리지 추상화 레이어(로컬 / 향후 Cloudflare R2)에 보존
        if let photo {
            let photoRecord = MissionPhotoRecord(
                id: UUID(),
                roomId: room.id,
                missionId: mission.id,
                dayNumber: mission.dayNumber,
                stopOrder: mission.stopOrder,
                placeId: mission.placeId,
                placeName: mission.placeName,
                category: mission.category,
                missionContent: mission.missionContent,
                aiComment: response.comment,
                capturedBy: currentMember.nickname,
                capturedAt: Date(),
                storageKey: "",
                remoteURLString: nil
            )
            if (try? await mediaStorage.saveMissionPhoto(jpegData: photo.jpegData, metadata: photoRecord)) != nil {
                await refreshSavedPhotoCount()
            }
        }

        // 이미 완료 처리 중이 아니라면 Supabase room_missions에 완료 상태 업데이트 -> 동행자 전원 실시간 동기화
        if !mission.isCompleted && !updatingMissionIDs.contains(mission.id) {
            updatingMissionIDs.insert(mission.id)
            defer { updatingMissionIDs.remove(mission.id) }

            var optimistic = mission
            optimistic.status = .completed
            optimistic.isCompleted = true
            optimistic.completedBy = currentMember.nickname
            optimistic.completedAt = Date()
            optimistic.skipReason = nil
            optimistic.skippedBy = nil
            optimistic.skippedAt = nil
            applyMissionUpdate(optimistic, isRemoteEvent: false)

            celebrationTrigger += 1
            let bannerTitle: String
            if response.softLockApplied {
                bannerTitle = "\(mission.placeName) 신뢰 통과 완료!"
            } else if response.verificationMode == .photoOnly {
                bannerTitle = "\(mission.placeName) 사진 단독 인증 완료!"
            } else {
                bannerTitle = "\(mission.placeName) AI 사진 인증 완료!"
            }
            showBanner(
                RealtimeActivityBanner(
                    iconName: response.softLockApplied
                        ? "checkmark.seal.fill"
                        : (response.verificationMode == .photoOnly ? "camera.aperture" : "sparkles"),
                    title: bannerTitle,
                    subtitle: response.comment,
                    isCompanionEvent: false
                )
            )

            do {
                let confirmed = try await roomService.updateMissionCompletion(
                    mission: mission,
                    isCompleted: true,
                    completedBy: currentMember.nickname
                )
                applyMissionUpdate(confirmed, isRemoteEvent: false)
                syncErrorInfo = nil
                pendingRetryAction = nil
            } catch {
                applyMissionUpdate(mission, isRemoteEvent: false)
                syncErrorInfo = AppErrorMapper.map(error, context: "실시간 미션 완료 반영")
                pendingRetryAction = { [weak self] in
                    await self?.completeMissionAfterVerification(mission, response: response, photo: nil)
                }
                haptics.playErrorShake()
            }
        }
    }

    func refreshSavedPhotoCount() async {
        if let records = try? await mediaStorage.loadPhotoRecords(for: room.id) {
            savedPhotoCount = RecapMediaFilter.eligiblePhotoRecords(from: records, missions: missions).count
        }
    }

    func retryLastFailedAction() async {
        let action = pendingRetryAction
        syncErrorInfo = nil
        pendingRetryAction = nil
        if let action {
            await action()
        } else {
            await refreshLatestRoomState()
        }
    }

    func dismissSyncError() {
        syncErrorInfo = nil
        pendingRetryAction = nil
    }

    func refreshLatestRoomState() async {
        do {
            let latestMissions = try await roomService.fetchMissions(roomId: room.id)
            if !latestMissions.isEmpty {
                missions = latestMissions.sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
            }
            let latestMembers = try await roomService.fetchMembers(roomId: room.id)
            if !latestMembers.isEmpty {
                members = latestMembers
            }
            syncErrorInfo = nil
            pendingRetryAction = nil
        } catch {
            syncErrorInfo = AppErrorMapper.map(error, context: "미션 보드 새로고침")
            pendingRetryAction = { [weak self] in
                await self?.refreshLatestRoomState()
            }
        }
    }

    // MARK: - Supabase Realtime / Mock 스트림 구독

    func observeRealtimeEvents() async {
        await refreshSavedPhotoCount()
        // 초기 최신 상태 동기화
        await refreshLatestRoomState()

        let stream = roomService.subscribe(roomId: room.id)
        for await event in stream {
            guard !Task.isCancelled else { break }
            handleRealtimeEvent(event)
        }
    }

    /// 로컬 Mock 모드에서 다른 동행자가 다음 미션을 실시간으로 완료하는 장면을 테스트
    func simulateCompanionCompletingActiveMission() async {
        guard let target = activeMission else { return }
        let otherMember = members.first(where: { $0.nickname != currentMember.nickname })?.nickname
        let simulatedName = otherMember ?? ["지민", "민수", "서연"].first(where: { $0 != currentMember.nickname }) ?? "동행자"

        _ = await roomService.simulateCompanionCompletion(
            roomId: room.id,
            mission: target,
            companionNickname: simulatedName
        )
    }

    // MARK: - Private Event Handling

    private func handleRealtimeEvent(_ event: RoomRealtimeEvent) {
        switch event {
        case .connectionStateChanged(let state):
            connectionState = state

        case .missionUpdated(let updated):
            let previous = missions.first(where: { $0.id == updated.id })
            let completedByOther = updated.isCompleted
                && previous?.isCompleted == false
                && updated.completedBy != currentMember.nickname
            let skippedByOther = updated.isSkipped
                && previous?.isSkipped != true
                && updated.skippedBy != currentMember.nickname
            let swappedPlace = previous != nil
                && previous?.placeId != updated.placeId
                && updated.isPending

            if swappedPlace {
                syncLocalItineraryForSwappedMission(updated)
            }

            applyMissionUpdate(updated, isRemoteEvent: true)

            if completedByOther {
                let actor = updated.completedBy ?? "동행자"
                haptics.playCompanionSyncPulse()
                companionSyncTrigger += 1
                showBanner(
                    RealtimeActivityBanner(
                        iconName: "checkmark.seal.fill",
                        title: "\(actor)님이 미션을 완료했어요!",
                        subtitle: "\(updated.placeName) · 다음 미션으로 자동 전환됨",
                        isCompanionEvent: true
                    )
                )
            } else if skippedByOther {
                let actor = updated.skippedBy ?? "동행자"
                let reasonSuffix = updated.skipReason.map { " (\($0))" } ?? ""
                haptics.playCompanionSyncPulse()
                companionSyncTrigger += 1
                showBanner(
                    RealtimeActivityBanner(
                        iconName: "forward.end.fill",
                        title: "\(actor)님이 장소를 건너뛰었어요",
                        subtitle: "\(updated.placeName)\(reasonSuffix) · 다음 미션으로 이동됨",
                        isCompanionEvent: true
                    )
                )
            } else if swappedPlace, !swappingMissionIDs.contains(updated.id), let previous {
                haptics.playCompanionSyncPulse()
                companionSyncTrigger += 1
                showBanner(
                    RealtimeActivityBanner(
                        iconName: "arrow.triangle.2.circlepath.circle.fill",
                        title: "\(previous.placeName) → \(updated.placeName)",
                        subtitle: "동행자가 방문 장소와 미션을 교체했어요",
                        isCompanionEvent: true
                    )
                )
            }

        case .missionInserted(let inserted):
            if !missions.contains(where: { $0.id == inserted.id }) {
                missions.append(inserted)
                missions.sort { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
            }

        case .memberJoined(let newMember):
            if !members.contains(where: { $0.id == newMember.id || $0.nickname == newMember.nickname }) {
                members.append(newMember)
                if newMember.nickname != currentMember.nickname {
                    haptics.playCompanionSyncPulse()
                    showBanner(
                        RealtimeActivityBanner(
                            iconName: "person.badge.plus",
                            title: "\(newMember.nickname)님이 방에 합류했어요",
                            subtitle: "이제 함께 실시간 미션을 진행할 수 있어요",
                            isCompanionEvent: true
                        )
                    )
                }
            }
        }
    }

    private func syncLocalItineraryForSwappedMission(_ updated: RoomMission) {
        guard
            let dayIndex = room.itinerary.days.firstIndex(where: { $0.dayNumber == updated.dayNumber }),
            let replacementPlace = RoutePlace.seedPlace(by: updated.placeId)
        else { return }

        let day = room.itinerary.days[dayIndex]
        guard let stopIndex = day.stops.firstIndex(where: { $0.order == updated.stopOrder }) else { return }
        guard day.stops[stopIndex].place.id != replacementPlace.id else { return }

        var newStops = day.stops
        let oldStop = newStops[stopIndex]
        newStops[stopIndex] = RouteStopItem(
            order: oldStop.order,
            place: replacementPlace,
            arrivalTime: oldStop.arrivalTime,
            departureTime: oldStop.departureTime,
            travelMinutesFromPrev: oldStop.travelMinutesFromPrev,
            distanceKmFromPrev: oldStop.distanceKmFromPrev,
            travelModeFromPrev: oldStop.travelModeFromPrev,
            slotLabel: oldStop.slotLabel,
            recommendedMission: updated.missionContent
        )
        let updatedDay = DayRoute(
            dayNumber: day.dayNumber,
            dayTitle: day.dayTitle,
            regionSlug: day.regionSlug,
            regionName: day.regionName,
            totalDistanceKm: day.totalDistanceKm,
            totalTravelMinutes: day.totalTravelMinutes,
            totalStayMinutes: day.totalStayMinutes,
            transitHopCount: day.transitHopCount,
            solverStatus: day.solverStatus,
            stops: newStops,
            routePolyline: newStops.map { RouteCoordinatePoint(lat: $0.place.lat, lng: $0.place.lng) }
        )
        let updatedItinerary = room.itinerary.replacingDay(at: dayIndex, with: updatedDay)
        room = room.replacingItinerary(updatedItinerary)
    }

    private func applyMissionUpdate(_ updated: RoomMission, isRemoteEvent: Bool) {
        if let idx = missions.firstIndex(where: { $0.id == updated.id }) {
            missions[idx] = updated
        } else if isRemoteEvent {
            missions.append(updated)
            missions.sort { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
        }
        activeRoomStore.updateSnapshot(from: currentSessionSnapshot)
    }

    private func showBanner(_ banner: RealtimeActivityBanner) {
        bannerDismissTask?.cancel()
        activityBanner = banner
        bannerDismissTask = Task {
            try? await Task.sleep(for: .seconds(3.6))
            guard !Task.isCancelled else { return }
            if activityBanner?.id == banner.id {
                activityBanner = nil
            }
        }
    }
}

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
    let room: TravelRoom
    let currentMember: RoomMember
    let connectionMode: RoomConnectionMode

    private(set) var members: [RoomMember]
    private(set) var missions: [RoomMission]
    private(set) var connectionState: RealtimeConnectionState
    var selectedDayNumber: Int
    private(set) var updatingMissionIDs: Set<UUID> = []
    private(set) var activityBanner: RealtimeActivityBanner?
    private(set) var celebrationTrigger: Int = 0
    private(set) var companionSyncTrigger: Int = 0
    private(set) var verificationComments: [UUID: String] = [:]
    private(set) var softLockPassedMissionIDs: Set<UUID> = []
    private(set) var savedPhotoCount: Int = 0
    private(set) var syncErrorInfo: UserFriendlyErrorInfo?

    private let roomService: any RoomServicing
    let mediaStorage: any MissionMediaStoring
    private let activeRoomStore: ActiveRoomStore
    private let haptics = HapticsManager.shared
    private var bannerDismissTask: Task<Void, Never>?
    private var pendingRetryAction: (() async -> Void)?

    init(
        session: RoomSession,
        roomService: any RoomServicing = CompanionRoomService.shared,
        mediaStorage: any MissionMediaStoring = LocalMissionMediaStorage.shared,
        activeRoomStore: ActiveRoomStore = .shared
    ) {
        self.room = session.room
        self.currentMember = session.currentMember
        self.connectionMode = session.connectionMode
        self.members = session.members
        self.missions = session.missions.sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
        self.connectionState = session.connectionMode == .mockLocal ? .mockLocal : .connecting
        self.selectedDayNumber = session.room.itinerary.days.first?.dayNumber ?? 1
        self.roomService = roomService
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
            connectionMode: connectionMode
        )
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

    /// 현재 일차에서 가장 먼저 수행해야 할 미완료 미션 ('다음 미션' 히어로 카드 대상)
    var activeMission: RoomMission? {
        missionsForSelectedDay.first { !$0.isCompleted }
    }

    var completedCountForSelectedDay: Int {
        missionsForSelectedDay.filter(\.isCompleted).count
    }

    var totalCountForSelectedDay: Int {
        missionsForSelectedDay.count
    }

    var progressRatioForSelectedDay: Double {
        guard totalCountForSelectedDay > 0 else { return 0 }
        return Double(completedCountForSelectedDay) / Double(totalCountForSelectedDay)
    }

    var progressPercentageForSelectedDay: Int {
        Int((progressRatioForSelectedDay * 100).rounded())
    }

    var isSelectedDayCompleted: Bool {
        totalCountForSelectedDay > 0 && completedCountForSelectedDay == totalCountForSelectedDay
    }

    var overallCompletedCount: Int {
        missions.filter(\.isCompleted).count
    }

    var overallTotalCount: Int {
        missions.count
    }

    var nextUnfinishedDayNumber: Int? {
        for day in availableDays where day.dayNumber != selectedDayNumber {
            let dayMissions = missions.filter { $0.dayNumber == day.dayNumber }
            if dayMissions.contains(where: { !$0.isCompleted }) {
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
        guard !updatingMissionIDs.contains(mission.id) else { return }
        let targetCompleted = !mission.isCompleted

        updatingMissionIDs.insert(mission.id)
        defer { updatingMissionIDs.remove(mission.id) }

        // 낙관적 UI 반영 (즉각적인 스프링 + 햅틱 피드백)
        var optimistic = mission
        optimistic.isCompleted = targetCompleted
        optimistic.completedBy = targetCompleted ? currentMember.nickname : nil
        optimistic.completedAt = targetCompleted ? Date() : nil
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

    // MARK: - GPS + AI 사진 미션 인증 통과 후 실시간 완료 반영 & 추억 사진 저장

    func completeMissionAfterVerification(
        _ mission: RoomMission,
        response: MissionVerifyResponse,
        photo: PreparedMissionPhoto?
    ) async {
        guard response.passed else { return }

        verificationComments[mission.id] = response.comment
        if response.softLockApplied {
            softLockPassedMissionIDs.insert(mission.id)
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
            optimistic.isCompleted = true
            optimistic.completedBy = currentMember.nickname
            optimistic.completedAt = Date()
            applyMissionUpdate(optimistic, isRemoteEvent: false)

            celebrationTrigger += 1
            showBanner(
                RealtimeActivityBanner(
                    iconName: response.softLockApplied ? "checkmark.seal.fill" : "sparkles",
                    title: response.softLockApplied
                        ? "\(mission.placeName) 신뢰 통과 완료!"
                        : "\(mission.placeName) AI 사진 인증 완료!",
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
            savedPhotoCount = records.count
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

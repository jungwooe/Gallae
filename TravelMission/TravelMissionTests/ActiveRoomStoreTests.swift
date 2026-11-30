import Foundation
import Testing
@testable import TravelMission

@Suite("활성 방 자동 복원 스토어 (ActiveRoomStore)")
struct ActiveRoomStoreTests {

    private func makeIsolatedDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.jungwoolee.TravelMissionTests.activeRoom.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test("세션 저장 후 앱 재실행을 시뮬레이션해 활성 방 기록과 스냅샷을 복원한다")
    func saveAndRestoreActiveRoomRecordAndSnapshot() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = PreviewRoomService.sampleSession()
        let store = ActiveRoomStore(defaults: defaults)
        store.save(session: session)

        // 새로운 인스턴스를 생성해 UserDefaults 영속 복원 검증
        let reloadedStore = ActiveRoomStore(defaults: defaults)
        let record = reloadedStore.activeRoom

        #expect(record != nil)
        #expect(record?.roomId == session.room.id)
        #expect(record?.inviteCode == session.room.inviteCode)
        #expect(record?.regionName == session.room.regionName)
        #expect(record?.regionSlug == session.room.regionSlug)
        #expect(record?.nickname == session.currentMember.nickname)
        #expect(record?.isHost == session.currentMember.isHost)
        #expect(record?.connectionMode == session.connectionMode)

        let cachedSnapshot = reloadedStore.cachedSessionSnapshot(for: session.room.id)
        #expect(cachedSnapshot?.room.id == session.room.id)
        #expect(cachedSnapshot?.missions.count == session.missions.count)
        #expect(cachedSnapshot?.members.count == session.members.count)
    }

    @Test("미션 완료 후 스냅샷 갱신이 UserDefaults에 반영된다")
    func updateSnapshotPersistsUpdatedMissionState() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initialSession = PreviewRoomService.sampleSession()
        let store = ActiveRoomStore(defaults: defaults)
        store.save(session: initialSession)

        var updatedMissions = initialSession.missions
        guard updatedMissions.count >= 2 else {
            Issue.record("샘플 세션에 최소 2개 이상의 미션이 필요합니다.")
            return
        }
        updatedMissions[1].isCompleted = true
        updatedMissions[1].completedBy = "지민"
        updatedMissions[1].completedAt = Date()

        let updatedSession = RoomSession(
            room: initialSession.room,
            members: initialSession.members,
            missions: updatedMissions,
            currentMember: initialSession.currentMember,
            connectionMode: initialSession.connectionMode
        )

        store.updateSnapshot(from: updatedSession)

        let reloadedStore = ActiveRoomStore(defaults: defaults)
        let restored = reloadedStore.cachedSessionSnapshot(for: initialSession.room.id)
        let targetMission = restored?.missions.first(where: { $0.id == updatedMissions[1].id })

        #expect(targetMission?.isCompleted == true)
        #expect(targetMission?.completedBy == "지민")
    }

    @Test("방 나가기·여행 종료 시 clear()가 활성 방과 스냅샷을 완전히 초기화한다")
    func clearRemovesActiveRoomAndSnapshot() {
        let (defaults, suiteName) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = PreviewRoomService.sampleSession()
        let store = ActiveRoomStore(defaults: defaults)
        store.save(session: session)
        #expect(store.activeRoom != nil)

        store.clear()

        #expect(store.activeRoom == nil)
        #expect(store.cachedSessionSnapshot(for: session.room.id) == nil)

        let reloadedStore = ActiveRoomStore(defaults: defaults)
        #expect(reloadedStore.activeRoom == nil)
        #expect(reloadedStore.cachedSessionSnapshot(for: session.room.id) == nil)
    }
}

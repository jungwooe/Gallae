import Foundation
import Observation

// MARK: - 진행 중인 여행 방 영속화 모델

nonisolated struct ActiveRoomRecord: Codable, Hashable, Sendable {
    let roomId: UUID
    let inviteCode: String
    let regionName: String
    let regionSlug: String
    let nickname: String
    let isHost: Bool
    let connectionMode: RoomConnectionMode
    let savedAt: Date
}

private nonisolated struct PersistedRoomSessionSnapshot: Codable, Sendable {
    let room: TravelRoom
    let members: [RoomMember]
    let missions: [RoomMission]
    let currentMember: RoomMember
    let connectionMode: RoomConnectionMode

    init(session: RoomSession) {
        self.room = session.room
        self.members = session.members
        self.missions = session.missions
        self.currentMember = session.currentMember
        self.connectionMode = session.connectionMode
    }

    var asRoomSession: RoomSession {
        RoomSession(
            room: room,
            members: members,
            missions: missions,
            currentMember: currentMember,
            connectionMode: connectionMode
        )
    }
}

// MARK: - UserDefaults 기반 활성 여행 방 자동 복원 스토어

@Observable
final class ActiveRoomStore {
    static let shared = ActiveRoomStore()

    private enum Keys {
        static let roomId = "travelMission.activeRoom.roomId"
        static let inviteCode = "travelMission.activeRoom.inviteCode"
        static let regionName = "travelMission.activeRoom.regionName"
        static let record = "travelMission.activeRoom.record"
        static let snapshot = "travelMission.activeRoom.snapshot"
    }

    private(set) var activeRoom: ActiveRoomRecord?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.activeRoom = Self.loadRecord(from: defaults)
    }

    func save(session: RoomSession) {
        let record = ActiveRoomRecord(
            roomId: session.room.id,
            inviteCode: session.room.inviteCode,
            regionName: session.room.regionName,
            regionSlug: session.room.regionSlug,
            nickname: session.currentMember.nickname,
            isHost: session.currentMember.isHost,
            connectionMode: session.connectionMode,
            savedAt: Date()
        )

        defaults.set(record.roomId.uuidString, forKey: Keys.roomId)
        defaults.set(record.inviteCode, forKey: Keys.inviteCode)
        defaults.set(record.regionName, forKey: Keys.regionName)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let recordData = try? encoder.encode(record) {
            defaults.set(recordData, forKey: Keys.record)
        }
        if let snapshotData = try? encoder.encode(PersistedRoomSessionSnapshot(session: session)) {
            defaults.set(snapshotData, forKey: Keys.snapshot)
        }

        activeRoom = record
    }

    func updateSnapshot(from session: RoomSession) {
        guard activeRoom?.roomId == session.room.id else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let snapshotData = try? encoder.encode(PersistedRoomSessionSnapshot(session: session)) {
            defaults.set(snapshotData, forKey: Keys.snapshot)
        }
    }

    func cachedSessionSnapshot(for roomId: UUID) -> RoomSession? {
        guard let data = defaults.data(forKey: Keys.snapshot) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(PersistedRoomSessionSnapshot.self, from: data),
              snapshot.room.id == roomId else {
            return nil
        }
        return snapshot.asRoomSession
    }

    func clear() {
        defaults.removeObject(forKey: Keys.roomId)
        defaults.removeObject(forKey: Keys.inviteCode)
        defaults.removeObject(forKey: Keys.regionName)
        defaults.removeObject(forKey: Keys.record)
        defaults.removeObject(forKey: Keys.snapshot)
        activeRoom = nil
    }

    private static func loadRecord(from defaults: UserDefaults) -> ActiveRoomRecord? {
        if let data = defaults.data(forKey: Keys.record) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(ActiveRoomRecord.self, from: data) {
                return decoded
            }
        }

        guard
            let idString = defaults.string(forKey: Keys.roomId),
            let roomId = UUID(uuidString: idString),
            let inviteCode = defaults.string(forKey: Keys.inviteCode),
            let regionName = defaults.string(forKey: Keys.regionName),
            !inviteCode.isEmpty
        else {
            return nil
        }

        return ActiveRoomRecord(
            roomId: roomId,
            inviteCode: inviteCode,
            regionName: regionName,
            regionSlug: "seochon-buamdong",
            nickname: defaults.string(forKey: "travelMission.memberNickname") ?? "동행자",
            isHost: false,
            connectionMode: .mockLocal,
            savedAt: Date()
        )
    }

    /// Preview 전용 독립 스토어 (앱 실데이터에 영향을 주지 않음)
    static func preview(activeRoom: ActiveRoomRecord? = nil) -> ActiveRoomStore {
        let suiteName = "preview.activeRoom.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        let store = ActiveRoomStore(defaults: defaults)
        store.activeRoom = activeRoom
        return store
    }
}

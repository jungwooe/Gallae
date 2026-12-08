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
    let isHostProxyMode: Bool
    let savedAt: Date

    init(
        roomId: UUID,
        inviteCode: String,
        regionName: String,
        regionSlug: String,
        nickname: String,
        isHost: Bool,
        connectionMode: RoomConnectionMode,
        isHostProxyMode: Bool = false,
        savedAt: Date
    ) {
        self.roomId = roomId
        self.inviteCode = inviteCode
        self.regionName = regionName
        self.regionSlug = regionSlug
        self.nickname = nickname
        self.isHost = isHost
        self.connectionMode = connectionMode
        self.isHostProxyMode = isHostProxyMode
        self.savedAt = savedAt
    }

    enum CodingKeys: String, CodingKey {
        case roomId
        case inviteCode
        case regionName
        case regionSlug
        case nickname
        case isHost
        case connectionMode
        case isHostProxyMode
        case savedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.roomId = try container.decode(UUID.self, forKey: .roomId)
        self.inviteCode = try container.decode(String.self, forKey: .inviteCode)
        self.regionName = try container.decode(String.self, forKey: .regionName)
        self.regionSlug = try container.decode(String.self, forKey: .regionSlug)
        self.nickname = try container.decode(String.self, forKey: .nickname)
        self.isHost = try container.decode(Bool.self, forKey: .isHost)
        self.connectionMode = try container.decode(RoomConnectionMode.self, forKey: .connectionMode)
        self.isHostProxyMode = try container.decodeIfPresent(Bool.self, forKey: .isHostProxyMode) ?? false
        self.savedAt = try container.decode(Date.self, forKey: .savedAt)
    }
}

private nonisolated struct PersistedRoomSessionSnapshot: Codable, Sendable {
    let room: TravelRoom
    let members: [RoomMember]
    let missions: [RoomMission]
    let currentMember: RoomMember
    let connectionMode: RoomConnectionMode
    let isHostProxyMode: Bool

    init(session: RoomSession) {
        self.room = session.room
        self.members = session.members
        self.missions = session.missions
        self.currentMember = session.currentMember
        self.connectionMode = session.connectionMode
        self.isHostProxyMode = session.isHostProxyMode
    }

    enum CodingKeys: String, CodingKey {
        case room
        case members
        case missions
        case currentMember
        case connectionMode
        case isHostProxyMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.room = try container.decode(TravelRoom.self, forKey: .room)
        self.members = try container.decode([RoomMember].self, forKey: .members)
        self.missions = try container.decode([RoomMission].self, forKey: .missions)
        self.currentMember = try container.decode(RoomMember.self, forKey: .currentMember)
        self.connectionMode = try container.decode(RoomConnectionMode.self, forKey: .connectionMode)
        self.isHostProxyMode = try container.decodeIfPresent(Bool.self, forKey: .isHostProxyMode) ?? false
    }

    var asRoomSession: RoomSession {
        RoomSession(
            room: room,
            members: members,
            missions: missions,
            currentMember: currentMember,
            connectionMode: connectionMode,
            isHostProxyMode: isHostProxyMode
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
            isHostProxyMode: session.isHostProxyMode,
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
        guard let currentRecord = activeRoom, currentRecord.roomId == session.room.id else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if currentRecord.isHostProxyMode != session.isHostProxyMode {
            let updatedRecord = ActiveRoomRecord(
                roomId: currentRecord.roomId,
                inviteCode: currentRecord.inviteCode,
                regionName: currentRecord.regionName,
                regionSlug: currentRecord.regionSlug,
                nickname: currentRecord.nickname,
                isHost: currentRecord.isHost,
                connectionMode: currentRecord.connectionMode,
                isHostProxyMode: session.isHostProxyMode,
                savedAt: Date()
            )
            if let recordData = try? encoder.encode(updatedRecord) {
                defaults.set(recordData, forKey: Keys.record)
            }
            activeRoom = updatedRecord
        }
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

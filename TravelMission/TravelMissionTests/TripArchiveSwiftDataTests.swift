import Foundation
import SwiftData
import Testing
@testable import TravelMission

private final class InMemoryMissionMediaStorage: MissionMediaStoring {
    nonisolated let providerName: String = "InMemoryTestStorage"
    private var recordsByRoom: [UUID: [MissionPhotoRecord]] = [:]
    private var dataByKey: [String: Data] = [:]

    func saveMissionPhoto(jpegData: Data, metadata: MissionPhotoRecord) async throws -> MissionPhotoRecord {
        let key = metadata.storageKey.isEmpty ? "test_\(metadata.missionId.uuidString).jpg" : metadata.storageKey
        let saved = MissionPhotoRecord(
            id: metadata.id,
            roomId: metadata.roomId,
            missionId: metadata.missionId,
            dayNumber: metadata.dayNumber,
            stopOrder: metadata.stopOrder,
            placeId: metadata.placeId,
            placeName: metadata.placeName,
            category: metadata.category,
            missionContent: metadata.missionContent,
            aiComment: metadata.aiComment,
            capturedBy: metadata.capturedBy,
            capturedAt: metadata.capturedAt,
            storageKey: key,
            remoteURLString: metadata.remoteURLString
        )
        recordsByRoom[metadata.roomId, default: []].append(saved)
        dataByKey[key] = jpegData
        return saved
    }

    func loadPhotoRecords(for roomId: UUID) async throws -> [MissionPhotoRecord] {
        recordsByRoom[roomId] ?? []
    }

    func loadPhotoData(for record: MissionPhotoRecord) async throws -> Data {
        dataByKey[record.storageKey] ?? Data()
    }

    func deletePhoto(id: UUID, roomId: UUID) async throws {
        recordsByRoom[roomId]?.removeAll { $0.id == id }
    }

    func uploadRecapVideo(localFileURL: URL, roomId: UUID) async throws -> URL {
        localFileURL
    }
}

@Suite("SwiftData 여행 기록함 (ArchivedTrip)")
struct TripArchiveSwiftDataTests {

    private func makeInMemoryContainer() throws -> ModelContainer {
        let schema = Schema([ArchivedTrip.self, ArchivedMissionRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    @Test("인메모리 SwiftData에 여행 기록을 저장하고 조회한다")
    func saveAndQueryArchivedTrip() async throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        let storage = InMemoryMissionMediaStorage()
        let session = PreviewRoomService.sampleSession()

        let archived = try await TripArchiveService.archiveCompletedTrip(
            room: session.room,
            members: session.members,
            missions: session.missions,
            slides: [],
            verificationComments: [session.missions[0].id: "서촌의 빛이 완벽하게 담긴 컷이에요!"],
            recapVideoURL: URL(string: "https://cdn.travelmission.example/recap/sample.mp4"),
            transition: .kenBurns,
            musicTrack: .seochonAcoustic,
            mediaStorage: storage,
            modelContext: context
        )

        let fetched = try context.fetch(FetchDescriptor<ArchivedTrip>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.id == archived.id)
        #expect(fetched.first?.roomId == session.room.id)
        #expect(fetched.first?.regionName == session.room.regionName)
        #expect(fetched.first?.companionNames == ["정우", "지민"])
        #expect(fetched.first?.missionRecords.count == session.missions.count)
        #expect(fetched.first?.recapVideoRemoteURLString == "https://cdn.travelmission.example/recap/sample.mp4")
        #expect(fetched.first?.sortedMissionRecords.first?.aiComment == "서촌의 빛이 완벽하게 담긴 컷이에요!")
    }

    @Test("같은 방(roomId)을 다시 아카이브하면 중복 생성 대신 최신 상태로 Upsert한다")
    func upsertSameRoomUpdatesExistingTripWithoutDuplication() async throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        let storage = InMemoryMissionMediaStorage()
        let session = PreviewRoomService.sampleSession()

        _ = try await TripArchiveService.archiveCompletedTrip(
            room: session.room,
            members: session.members,
            missions: session.missions,
            slides: [],
            verificationComments: [:],
            recapVideoURL: nil,
            transition: nil,
            musicTrack: nil,
            mediaStorage: storage,
            modelContext: context
        )

        // 모든 미션을 완료 처리한 뒤 동일 roomId로 재저장
        let allCompletedMissions = session.missions.map { mission -> RoomMission in
            var copy = mission
            copy.isCompleted = true
            copy.completedBy = "정우"
            copy.completedAt = Date()
            return copy
        }

        _ = try await TripArchiveService.archiveCompletedTrip(
            room: session.room,
            members: session.members,
            missions: allCompletedMissions,
            slides: [],
            verificationComments: [:],
            recapVideoURL: URL(string: "https://cdn.travelmission.example/recap/final.mp4"),
            transition: .crossDissolve,
            musicTrack: .seongsuCityPop,
            mediaStorage: storage,
            modelContext: context
        )

        let fetchedTrips = try context.fetch(FetchDescriptor<ArchivedTrip>())
        #expect(fetchedTrips.count == 1)
        #expect(fetchedTrips.first?.completedMissionCount == allCompletedMissions.count)
        #expect(fetchedTrips.first?.completionPercentage == 100)
        #expect(fetchedTrips.first?.recapTransition == .crossDissolve)
        #expect(fetchedTrips.first?.recapMusic == .seongsuCityPop)
    }

    @Test("여행 기록 삭제 시 ArchivedTrip과 하위 ArchivedMissionRecord가 함께 삭제된다")
    func deleteTripRemovesTripAndCascadesRecords() async throws {
        let container = try makeInMemoryContainer()
        let context = ModelContext(container)
        let storage = InMemoryMissionMediaStorage()
        let session = PreviewRoomService.sampleSession()

        let archived = try await TripArchiveService.archiveCompletedTrip(
            room: session.room,
            members: session.members,
            missions: session.missions,
            slides: [],
            verificationComments: [:],
            recapVideoURL: nil,
            transition: nil,
            musicTrack: nil,
            mediaStorage: storage,
            modelContext: context
        )

        #expect(try context.fetchCount(FetchDescriptor<ArchivedTrip>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ArchivedMissionRecord>()) == session.missions.count)

        await TripArchiveService.deleteTrip(archived, in: context)

        #expect(try context.fetchCount(FetchDescriptor<ArchivedTrip>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ArchivedMissionRecord>()) == 0)
    }
}

import Foundation
import SwiftData
import Testing
@testable import TravelMission

private final class SkipTestInMemoryMediaStorage: MissionMediaStoring {
    nonisolated let providerName: String = "SkipTestInMemoryStorage"
    private var recordsByRoom: [UUID: [MissionPhotoRecord]] = [:]
    private var dataByKey: [String: Data] = [:]

    func saveMissionPhoto(jpegData: Data, metadata: MissionPhotoRecord) async throws -> MissionPhotoRecord {
        let key = metadata.storageKey.isEmpty ? "photo_\(metadata.missionId.uuidString.lowercased()).jpg" : metadata.storageKey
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

@Suite("실내 사진 단독 인증(photo_only_fallback) · 미션 건너뛰기(skipped) · 리캡/기록함 정합성")
struct PhotoOnlyFallbackAndSkippedMissionTests {

    // MARK: - 1. photo_only_fallback 요청 인코딩 & 응답 디코딩

    @Test("MissionVerifyRequestPayload가 photo_only_fallback 플래그를 JSON snake_case로 정확히 인코딩한다")
    func photoOnlyFallbackRequestEncoding() throws {
        let payload = MissionVerifyRequestPayload(
            missionId: "mission-001",
            roomId: "room-001",
            placeId: "seochon-archivist",
            placeName: "아키비스트 서촌",
            placeCategory: "cafe",
            isLargeVenue: false,
            missionDescription: "아인슈페너 크림 건배 샷 남기기",
            currentLat: 37.5810,
            currentLng: 126.9765,
            targetLat: 37.5775,
            targetLng: 126.9735,
            imageBase64: "dGVzdA==",
            mimeType: "image/jpeg",
            photoOnlyFallback: true
        )

        let data = try JSONEncoder().encode(payload)
        let jsonObject = try JSONSerialization.jsonObject(with: data) as? [String: Any]

        #expect(jsonObject?["photo_only_fallback"] as? Bool == true)
        #expect(jsonObject?["mission_id"] as? String == "mission-001")
        #expect(jsonObject?["place_id"] as? String == "seochon-archivist")

        let defaultPayload = MissionVerifyRequestPayload(
            missionId: "mission-002",
            roomId: "room-001",
            placeId: "seochon-archivist",
            placeName: "아키비스트 서촌",
            placeCategory: "cafe",
            isLargeVenue: false,
            missionDescription: "아인슈페너 크림 건배 샷 남기기",
            currentLat: 37.5775,
            currentLng: 126.9735,
            targetLat: 37.5775,
            targetLng: 126.9735,
            imageBase64: "dGVzdA=="
        )
        let defaultData = try JSONEncoder().encode(defaultPayload)
        let defaultJSON = try JSONSerialization.jsonObject(with: defaultData) as? [String: Any]
        #expect(defaultJSON?["photo_only_fallback"] as? Bool == false)
    }

    @Test("MissionVerifyResponse가 verification_mode=photo_only와 구버전 응답을 모두 안전하게 디코딩한다")
    func verificationModeDecoding() throws {
        let photoOnlyJSON = """
        {
          "passed": true,
          "comment": "실내에서도 멋진 컷이에요!",
          "gps_verified": false,
          "distance_meters": 410.5,
          "allowed_radius_meters": 150,
          "verification_stage": "ai_passed",
          "verification_mode": "photo_only",
          "soft_lock_applied": false,
          "failure_count": 0,
          "remaining_attempts_until_soft_lock": 2,
          "ai_provider": "gemini-3.5-flash-lite"
        }
        """

        let decoded = try JSONDecoder().decode(MissionVerifyResponse.self, from: Data(photoOnlyJSON.utf8))
        #expect(decoded.passed == true)
        #expect(decoded.gpsVerified == false)
        #expect(decoded.verificationMode == .photoOnly)
        #expect(decoded.verificationMode.isPhotoOnly == true)

        let legacyJSON = """
        {
          "passed": true,
          "comment": "현장 인증 통과!",
          "gps_verified": true,
          "distance_meters": 22.0,
          "allowed_radius_meters": 150,
          "verification_stage": "ai_passed",
          "soft_lock_applied": false,
          "failure_count": 0,
          "remaining_attempts_until_soft_lock": 2,
          "ai_provider": "gemini-3.5-flash-lite"
        }
        """
        let legacyDecoded = try JSONDecoder().decode(MissionVerifyResponse.self, from: Data(legacyJSON.utf8))
        #expect(legacyDecoded.verificationMode == .gpsAndPhoto)
    }

    @Test("photo_only 모드에서는 GPS 미통과여도 3회차 소프트 락이 정상 발동하며 verificationMode를 유지한다")
    func softLockAppliesInPhotoOnlyMode() {
        let thirdFailure = MissionVerifyResponse(
            passed: false,
            comment: "한 번 더 선명하게 찍어볼까요?",
            gpsVerified: false,
            distanceMeters: 380.0,
            allowedRadiusMeters: 150,
            verificationStage: .aiFailed,
            verificationMode: .photoOnly,
            softLockApplied: false,
            failureCount: 3,
            remainingAttemptsUntilSoftLock: 0,
            aiProvider: "gemini-3.5-flash-lite"
        )

        #expect(
            MissionSoftLockPolicy.willTriggerSoftLockOnNextSubmit(
                gpsVerified: false,
                isPhotoOnlyFallback: true,
                consecutiveFailureCount: 2
            ) == true
        )

        let evaluated = MissionSoftLockPolicy.evaluate(response: thirdFailure, previousFailureCount: 2)
        #expect(evaluated.resolvedResponse.passed == true)
        #expect(evaluated.resolvedResponse.softLockApplied == true)
        #expect(evaluated.resolvedResponse.verificationMode == .photoOnly)
        #expect(evaluated.resolvedResponse.verificationStage == .softLockPassed)
        #expect(evaluated.updatedFailureCount == 0)
    }

    #if DEBUG
    @Test("DEBUG 오프라인 폴백은 반경 밖 요청에서 photo_only_fallback 여부에 따라 통과·실패를 분기한다")
    func debugOfflineFallbackHandlesPhotoOnlyFallback() {
        let outOfRangeStandard = MissionVerifyRequestPayload(
            missionId: "m-1",
            roomId: "r-1",
            placeId: "seochon-archivist",
            placeName: "아키비스트 서촌",
            placeCategory: "cafe",
            isLargeVenue: false,
            missionDescription: "커피 인증",
            currentLat: 37.5810,
            currentLng: 126.9765,
            targetLat: 37.5775,
            targetLng: 126.9735,
            imageBase64: "dGVzdA==",
            photoOnlyFallback: false
        )
        let standardResponse = MissionVerificationAPIService.makeOfflineDebugFallbackResponse(for: outOfRangeStandard)
        #expect(standardResponse.passed == false)
        #expect(standardResponse.verificationStage == .gpsFailed)
        #expect(standardResponse.verificationMode == .gpsAndPhoto)

        let outOfRangePhotoOnly = MissionVerifyRequestPayload(
            missionId: "m-1",
            roomId: "r-1",
            placeId: "seochon-archivist",
            placeName: "아키비스트 서촌",
            placeCategory: "cafe",
            isLargeVenue: false,
            missionDescription: "커피 인증",
            currentLat: 37.5810,
            currentLng: 126.9765,
            targetLat: 37.5775,
            targetLng: 126.9735,
            imageBase64: "dGVzdA==",
            photoOnlyFallback: true
        )
        let photoOnlyResponse = MissionVerificationAPIService.makeOfflineDebugFallbackResponse(for: outOfRangePhotoOnly)
        #expect(photoOnlyResponse.passed == true)
        #expect(photoOnlyResponse.gpsVerified == false)
        #expect(photoOnlyResponse.verificationStage == .aiPassed)
        #expect(photoOnlyResponse.verificationMode == .photoOnly)
    }
    #endif

    // MARK: - 2. skipped 상태 디코딩 (Supabase Realtime / REST 호환)

    @Test("RoomMission이 Supabase의 skipped 상태와 사유·시각 필드를 정확히 디코딩한다")
    func skippedRoomMissionDecoding() throws {
        let missionID = UUID()
        let roomID = UUID()
        let skippedJSON = """
        {
          "id": "\(missionID.uuidString.lowercased())",
          "room_id": "\(roomID.uuidString.lowercased())",
          "day_number": 1,
          "stop_order": 2,
          "place_id": "seochon-tongin-market",
          "place_name": "통인시장",
          "category": "attraction",
          "mission_content": "엽전 도시락 반찬 인증샷 찍기",
          "status": "skipped",
          "is_completed": false,
          "completed_by": null,
          "completed_at": null,
          "skip_reason": "휴무/웨이팅",
          "skipped_by": "지민",
          "skipped_at": "2026-12-03T12:30:00Z"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(RoomMission.self, from: Data(skippedJSON.utf8))

        #expect(decoded.id == missionID)
        #expect(decoded.status == .skipped)
        #expect(decoded.isSkipped == true)
        #expect(decoded.isCompleted == false)
        #expect(decoded.isPending == false)
        #expect(decoded.isResolved == true)
        #expect(decoded.skipReason == "휴무/웨이팅")
        #expect(decoded.skippedBy == "지민")
        #expect(decoded.skippedAt != nil)
        #expect(decoded.completedBy == nil)

        // status 컬럼이 없는 구버전 레코드 하위 호환 디코딩 검증
        let legacyCompletedJSON = """
        {
          "id": "\(UUID().uuidString.lowercased())",
          "room_id": "\(roomID.uuidString.lowercased())",
          "day_number": 1,
          "stop_order": 1,
          "place_id": "seochon-daelim-museum",
          "place_name": "대림미술관",
          "category": "attraction",
          "mission_content": "파사드 앞 인증샷",
          "is_completed": true,
          "completed_by": "정우",
          "completed_at": "2026-12-03T11:00:00Z"
        }
        """
        let legacy = try decoder.decode(RoomMission.self, from: Data(legacyCompletedJSON.utf8))
        #expect(legacy.status == .completed)
        #expect(legacy.isCompleted == true)
        #expect(legacy.isSkipped == false)
    }

    // MARK: - 3. 완료 + 건너뜀 혼합 시 여행 종료 및 리캡 진입 가능 판정

    @Test("완료(completed)와 건너뜀(skipped)이 혼합되어 pending이 0개이면 여행 완료 및 리캡 진입이 가능하다")
    func mixedCompletedAndSkippedAllowsTripCompletionAndRecap() async {
        let session = PreviewRoomService.sampleSession()
        let store = ActiveRoomStore.preview()
        let viewModel = MissionBoardViewModel(
            session: session,
            roomService: PreviewRoomService(),
            activeRoomStore: store
        )

        #expect(viewModel.isTripCompleted == false)
        #expect(viewModel.canEnterRecap == false)

        // 남은 미션들을 완료와 건너뜀으로 혼합 처리
        let allMissions = viewModel.missions
        for (index, mission) in allMissions.enumerated() where mission.isPending {
            if index.isMultiple(of: 2) {
                let response = MissionVerifyResponse(
                    passed: true,
                    comment: "사진 단독 인증 통과!",
                    gpsVerified: false,
                    distanceMeters: 350.0,
                    allowedRadiusMeters: 150,
                    verificationStage: .aiPassed,
                    verificationMode: .photoOnly,
                    softLockApplied: false,
                    failureCount: 0,
                    remainingAttemptsUntilSoftLock: 2,
                    aiProvider: "gemini-3.5-flash-lite"
                )
                await viewModel.completeMissionAfterVerification(mission, response: response, photo: nil)
                #expect(viewModel.photoOnlyMissionIDs.contains(mission.id))
            } else {
                await viewModel.skipMission(mission, reason: MissionSkipReason.closedOrWaiting.rawValue)
            }
        }

        #expect(viewModel.overallPendingCount == 0)
        #expect(viewModel.overallCompletedCount > 0)
        #expect(viewModel.overallSkippedCount > 0)
        #expect(viewModel.overallResolvedCount == viewModel.overallTotalCount)
        #expect(viewModel.isTripCompleted == true)
        #expect(viewModel.canEnterRecap == true)
        #expect(viewModel.isSelectedDayCompleted == true)
        #expect(viewModel.activeMission == nil)
    }

    // MARK: - 4. 리캡 미디어 필터링 및 SwiftData 기록함 정합성

    @Test("RecapMediaFilter는 skipped 미션 사진을 자동 제외하고 완료 사진이 0장이면 리캡 생성 불가로 판정한다")
    func recapMediaFilteringExcludesSkippedMissions() {
        let roomID = UUID()
        let completedMission = RoomMission(
            id: UUID(),
            roomId: roomID,
            dayNumber: 1,
            stopOrder: 1,
            placeId: "seochon-daelim-museum",
            placeName: "대림미술관",
            category: .attraction,
            missionContent: "인증샷 남기기",
            status: .completed,
            isCompleted: true,
            completedBy: "정우",
            completedAt: Date()
        )
        let skippedMission = RoomMission(
            id: UUID(),
            roomId: roomID,
            dayNumber: 1,
            stopOrder: 2,
            placeId: "seochon-tongin-market",
            placeName: "통인시장",
            category: .attraction,
            missionContent: "시장 먹방 인증",
            status: .skipped,
            isCompleted: false,
            skipReason: "휴무/웨이팅",
            skippedBy: "지민",
            skippedAt: Date()
        )

        let completedPhoto = MissionPhotoRecord(
            id: UUID(),
            roomId: roomID,
            missionId: completedMission.id,
            dayNumber: 1,
            stopOrder: 1,
            placeId: completedMission.placeId,
            placeName: completedMission.placeName,
            category: .attraction,
            missionContent: completedMission.missionContent,
            aiComment: "완벽해요!",
            capturedBy: "정우",
            capturedAt: Date(),
            storageKey: "completed.jpg",
            remoteURLString: nil
        )
        let skippedPhoto = MissionPhotoRecord(
            id: UUID(),
            roomId: roomID,
            missionId: skippedMission.id,
            dayNumber: 1,
            stopOrder: 2,
            placeId: skippedMission.placeId,
            placeName: skippedMission.placeName,
            category: .attraction,
            missionContent: skippedMission.missionContent,
            aiComment: nil,
            capturedBy: "지민",
            capturedAt: Date(),
            storageKey: "skipped.jpg",
            remoteURLString: nil
        )

        let filtered = RecapMediaFilter.eligiblePhotoRecords(
            from: [skippedPhoto, completedPhoto],
            missions: [completedMission, skippedMission]
        )
        #expect(filtered.count == 1)
        #expect(filtered.first?.missionId == completedMission.id)
        #expect(RecapMediaFilter.canGenerateRecap(photoRecords: [skippedPhoto, completedPhoto], missions: [completedMission, skippedMission]) == true)

        // 완료 사진이 0장이고 건너뛴 미션 사진만 있는 경우 리캡 생성 불가
        #expect(RecapMediaFilter.canGenerateRecap(photoRecords: [skippedPhoto], missions: [skippedMission]) == false)
        #expect(RecapMediaFilter.eligibleMissionsForRecap(from: [skippedMission]).isEmpty)
    }

    @Test("SwiftData 아카이브가 skipped 미션 메타데이터를 보존하고 사진 그리드에서는 제외한다")
    func swiftDataArchivePreservesSkippedAndPhotoOnlyMetadata() async throws {
        let schema = Schema([ArchivedTrip.self, ArchivedMissionRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = ModelContext(container)
        let storage = SkipTestInMemoryMediaStorage()
        let session = PreviewRoomService.sampleSession()

        var missions = session.missions
        guard missions.count >= 2 else {
            Issue.record("최소 2개 이상의 샘플 미션이 필요합니다.")
            return
        }

        // 첫 번째 미션은 사진 단독 인증 완료, 두 번째 미션은 건너뜀으로 설정
        missions[0] = RoomMission(
            id: missions[0].id,
            roomId: missions[0].roomId,
            dayNumber: missions[0].dayNumber,
            stopOrder: missions[0].stopOrder,
            placeId: missions[0].placeId,
            placeName: missions[0].placeName,
            category: missions[0].category,
            missionContent: missions[0].missionContent,
            status: .completed,
            isCompleted: true,
            completedBy: "정우",
            completedAt: Date()
        )
        missions[1] = missions[1].markedSkipped(
            reason: MissionSkipReason.scheduleChange.rawValue,
            skippedBy: "지민",
            at: Date()
        )

        // 두 미션 모두 스토리지에 사진이 있었다고 가정해도 skipped 미션 사진은 아카이브 시 제외되어야 함
        for mission in missions.prefix(2) {
            let meta = MissionPhotoRecord(
                id: UUID(),
                roomId: session.room.id,
                missionId: mission.id,
                dayNumber: mission.dayNumber,
                stopOrder: mission.stopOrder,
                placeId: mission.placeId,
                placeName: mission.placeName,
                category: mission.category,
                missionContent: mission.missionContent,
                aiComment: "테스트 코멘트",
                capturedBy: "정우",
                capturedAt: Date(),
                storageKey: "",
                remoteURLString: nil
            )
            _ = try await storage.saveMissionPhoto(jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]), metadata: meta)
        }

        let archived = try await TripArchiveService.archiveCompletedTrip(
            room: session.room,
            members: session.members,
            missions: missions,
            slides: [],
            verificationComments: [missions[0].id: "실내 사진 단독 인증 완료!"],
            verificationModes: [missions[0].id: .photoOnly],
            recapVideoURL: nil,
            transition: nil,
            musicTrack: nil,
            mediaStorage: storage,
            modelContext: context
        )

        #expect(archived.skippedMissionCount == 1)
        #expect(archived.completedMissionCount == 1)
        #expect(archived.photoMissionRecords.count == 1)
        #expect(archived.photoMissionRecords.first?.missionId == missions[0].id)

        let sorted = archived.sortedMissionRecords
        #expect(sorted[0].isCompleted == true)
        #expect(sorted[0].isPhotoOnlyVerified == true)
        #expect(sorted[1].isSkipped == true)
        #expect(sorted[1].isCompleted == false)
        #expect(sorted[1].skipReason == "일정 변경")
        #expect(sorted[1].skippedBy == "지민")
        #expect(sorted[1].hasPhoto == false)
    }
}

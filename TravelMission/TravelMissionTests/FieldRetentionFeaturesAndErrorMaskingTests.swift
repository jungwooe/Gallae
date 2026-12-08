import Foundation
import Testing
@testable import TravelMission

@Suite("현장 이탈 방지 기능 2종(스팟 즉시 교체·방장 대표 기록 모드) 및 원시 JSON 오류 마스킹")
struct FieldRetentionFeaturesAndErrorMaskingTests {

    private func makeIsolatedStore() -> (store: ActiveRoomStore, defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.jungwoolee.TravelMissionTests.fieldRetention.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (ActiveRoomStore(defaults: defaults), defaults, suiteName)
    }

    // MARK: - 1. AppErrorMapper 원시 JSON / PGRST204 한국어 마스킹 검증

    @Test("AppErrorMapper가 PGRST204 원시 JSON 오류 문자열을 사용자 화면에 노출하지 않고 한국어 안내로 마스킹한다")
    func appErrorMapperMasksRawPostgrestPGRST204JSON() {
        let rawPGRST204 = """
        {"code":"PGRST204","details":null,"hint":null,"message":"Could not find the 'status' column of 'room_missions' in the schema cache"}
        """

        let roomError = CompanionRoomError.serverError(statusCode: 400, message: rawPGRST204)
        let mapped = AppErrorMapper.map(roomError, context: "미션 상태 동기화")

        #expect(mapped.title == "동행자 방 동기화 오류")
        #expect(mapped.message == AppErrorMapper.defaultSyncFallbackMessage)
        #expect(mapped.isRetryable == true)
        #expect(!mapped.message.contains("{"))
        #expect(!mapped.message.contains("}"))
        #expect(!mapped.message.contains("\"code\":"))
        #expect(!mapped.message.contains("PGRST"))
        #expect(!mapped.message.contains("PGRST204"))
        #expect(!mapped.message.contains("schema cache"))

        // CompanionRoomError.localizedDescription 자체도 원시 JSON을 노출하지 않아야 함
        let directDescription = roomError.localizedDescription
        #expect(!directDescription.contains("{"))
        #expect(!directDescription.contains("}"))
        #expect(!directDescription.contains("PGRST204"))
    }

    @Test("AppErrorMapper가 인증 API·임의 NSError의 원시 JSON 오류도 마스킹하고 정상 한국어 메시지는 유지한다")
    func appErrorMapperMasksOtherRawJSONAndPreservesCleanKoreanMessage() {
        let rawVerifyJSON = #"{"code":"PGRST116","detail":"JSON object requested, multiple (or no) rows returned"}"#
        let mappedVerify = AppErrorMapper.map(
            MissionVerificationAPIError.serverError(statusCode: 400, message: rawVerifyJSON),
            context: "AI 미션 인증"
        )
        #expect(!mappedVerify.message.contains("{"))
        #expect(!mappedVerify.message.contains("}"))
        #expect(!mappedVerify.message.contains("\"code\":"))
        #expect(!mappedVerify.message.contains("PGRST"))
        #expect(mappedVerify.isRetryable == true)

        let rawNSError = NSError(
            domain: "SupabasePostgREST",
            code: 400,
            userInfo: [
                NSLocalizedDescriptionKey: #"{"code":"PGRST205","message":"Could not find table public.room_missions"}"#
            ]
        )
        let mappedGeneric = AppErrorMapper.map(rawNSError, context: "동기화")
        #expect(!mappedGeneric.message.contains("{"))
        #expect(!mappedGeneric.message.contains("}"))
        #expect(!mappedGeneric.message.contains("PGRST"))
        #expect(mappedGeneric.message == AppErrorMapper.defaultSyncFallbackMessage)

        let cleanKoreanError = MissionVerificationAPIError.serverError(
            statusCode: 400,
            message: "사진이 조금 어둡게 찍혔어요. 밝은 곳에서 다시 촬영해 주세요."
        )
        let mappedClean = AppErrorMapper.map(cleanKoreanError, context: "AI 미션 인증")
        #expect(mappedClean.message == "사진이 조금 어둡게 찍혔어요. 밝은 곳에서 다시 촬영해 주세요.")
        #expect(mappedClean.isRetryable == false)
    }

    // MARK: - 2. 방장 대표 기록 모드 상태 전환 & 영속 복원 검증

    @Test("2인 이상 코스에서 방장 대표 기록 모드를 선택하면 초대 대기를 건너뛰고 즉시 미션 보드 상태로 전환·저장된다")
    func hostProxyModeTransitionsImmediatelyAndPersists() async {
        let (store, defaults, suiteName) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let duoRoute = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .dayTrip,
            partySize: .duo,
            relationship: .coupleDate
        )
        let routeVM = RouteRecommendationViewModel(
            initialRoute: duoRoute,
            routeService: PreviewRouteAPIService(),
            roomService: PreviewRoomService(),
            activeRoomStore: store
        )

        #expect(routeVM.supportsHostProxyMode == true)
        #expect(PartySize.solo.isMultiPerson == false)
        #expect(PartySize.duo.isMultiPerson == true)
        #expect(PartySize.smallGroup.isMultiPerson == true)
        #expect(PartySize.largeGroup.isMultiPerson == true)

        await routeVM.startTripAndCreateRoom(hostNickname: "정우")
        guard let createdSession = routeVM.inviteSheetSession else {
            Issue.record("방 생성 후 초대 시트 세션이 설정되어야 합니다.")
            return
        }
        #expect(createdSession.isHostProxyMode == false)

        // 동행자 앱 미설치 -> 방장 대표 기록 모드 선택
        routeVM.enterMissionBoardInHostProxyMode(session: createdSession)

        #expect(routeVM.inviteSheetSession == nil)
        #expect(routeVM.activeRoomSession?.isHostProxyMode == true)
        #expect(routeVM.activeRoomSession?.room.id == createdSession.room.id)
        #expect(routeVM.activeRoomSession?.room.inviteCode == createdSession.room.inviteCode)

        // UserDefaults 기반 ActiveRoomStore 재로드 시에도 대표 기록 모드가 보존되어야 함
        let reloadedStore = ActiveRoomStore(defaults: defaults)
        #expect(reloadedStore.activeRoom?.isHostProxyMode == true)
        #expect(reloadedStore.cachedSessionSnapshot(for: createdSession.room.id)?.isHostProxyMode == true)

        // 1인 여행 코스에서는 대표 기록 모드 옵션을 노출하지 않음
        let soloRoute = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .walking,
            duration: .dayTrip,
            partySize: .solo,
            relationship: .soloHealing
        )
        let soloVM = RouteRecommendationViewModel(
            initialRoute: soloRoute,
            routeService: PreviewRouteAPIService(),
            roomService: PreviewRoomService(),
            activeRoomStore: store
        )
        #expect(soloVM.supportsHostProxyMode == false)
    }

    @Test("대표 기록 모드로 진입한 MissionBoardViewModel이 미션 완료부터 리캡 진입 가능 상태까지 끊김 없이 완주한다")
    func hostProxyModeBoardCompletesThroughToRecap() async {
        let (store, defaults, suiteName) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = PreviewRoomService.sampleSession(isHostProxyMode: true)
        store.save(session: session)

        let boardVM = MissionBoardViewModel(
            session: session,
            roomService: PreviewRoomService(),
            routeService: PreviewRouteAPIService(),
            activeRoomStore: store
        )

        #expect(boardVM.isHostProxyMode == true)
        #expect(boardVM.currentSessionSnapshot.isHostProxyMode == true)

        for mission in boardVM.missions where mission.isPending {
            let response = MissionVerifyResponse(
                passed: true,
                comment: "방장 대표 기록 인증 통과!",
                gpsVerified: true,
                distanceMeters: 18.0,
                allowedRadiusMeters: 150,
                verificationStage: .aiPassed,
                verificationMode: .gpsAndPhoto,
                softLockApplied: false,
                failureCount: 0,
                remainingAttemptsUntilSoftLock: 2,
                aiProvider: "debug-offline"
            )
            await boardVM.completeMissionAfterVerification(mission, response: response, photo: nil)
        }

        #expect(boardVM.overallPendingCount == 0)
        #expect(boardVM.isTripCompleted == true)
        #expect(boardVM.canEnterRecap == true)
    }

    // MARK: - 3. 진행 중 pending 스팟 교체 모델·방 상태·로컬 캐시 반영 검증

    @Test("진행 중 pending 미션의 스팟을 교체하면 장소·미션·동선·로컬 캐시가 즉시 반영되고 completed/skipped에는 적용되지 않는다")
    func pendingSpotSwapUpdatesMissionItineraryAndLocalCacheOnlyForPending() async {
        let (store, defaults, suiteName) = makeIsolatedStore()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let session = PreviewRoomService.sampleSession()
        store.save(session: session)

        let boardVM = MissionBoardViewModel(
            session: session,
            roomService: PreviewRoomService(),
            routeService: PreviewRouteAPIService(),
            activeRoomStore: store
        )

        guard let completedMission = boardVM.missions.first(where: \.isCompleted),
              let pendingMission = boardVM.missions.first(where: \.isPending) else {
            Issue.record("샘플 세션에 완료 미션과 대기(pending) 미션이 모두 필요합니다.")
            return
        }

        // completed 미션은 교체 불가
        #expect(boardVM.canSwapMission(completedMission) == false)
        await boardVM.swapMission(completedMission)
        let afterCompletedAttempt = boardVM.missions.first(where: { $0.id == completedMission.id })
        #expect(afterCompletedAttempt?.placeId == completedMission.placeId)
        #expect(afterCompletedAttempt?.isCompleted == true)

        // pending 미션 교체 실행
        #expect(boardVM.canSwapMission(pendingMission) == true)
        let originalPlaceId = pendingMission.placeId
        let originalPlaceName = pendingMission.placeName
        let originalOrder = pendingMission.stopOrder
        let originalDay = pendingMission.dayNumber

        await boardVM.swapMission(pendingMission)

        guard let swapped = boardVM.missions.first(where: { $0.id == pendingMission.id }) else {
            Issue.record("교체 후에도 동일 미션 슬롯 ID가 유지되어야 합니다.")
            return
        }
        #expect(swapped.dayNumber == originalDay)
        #expect(swapped.stopOrder == originalOrder)
        #expect(swapped.status == .pending)
        #expect(swapped.isCompleted == false)
        #expect(swapped.placeId != originalPlaceId)
        #expect(swapped.placeName != originalPlaceName)
        #expect(!swapped.missionContent.isEmpty)

        // 동선(room.itinerary) 및 stopDetail에도 새 장소가 반영되어야 함
        let updatedStop = boardVM.stopDetail(for: swapped)
        #expect(updatedStop?.place.id == swapped.placeId)
        #expect(updatedStop?.place.name == swapped.placeName)

        // 로컬 캐시(ActiveRoomStore 스냅샷)에도 교체된 미션과 동선이 저장되어야 함
        let cached = store.cachedSessionSnapshot(for: session.room.id)
        let cachedMission = cached?.missions.first(where: { $0.id == pendingMission.id })
        #expect(cachedMission?.placeId == swapped.placeId)
        #expect(cachedMission?.placeName == swapped.placeName)
        #expect(cachedMission?.missionContent == swapped.missionContent)

        let cachedDayStops = cached?.room.itinerary.days
            .first(where: { $0.dayNumber == originalDay })?
            .stops
        #expect(cachedDayStops?.contains(where: { $0.place.id == swapped.placeId }) == true)

        // skipped 미션은 교체 불가
        await boardVM.skipMission(swapped, reason: MissionSkipReason.closedOrWaiting.rawValue)
        guard let skippedMission = boardVM.missions.first(where: { $0.id == swapped.id }) else {
            Issue.record("건너뛴 미션을 찾지 못했습니다.")
            return
        }
        #expect(skippedMission.isSkipped == true)
        #expect(boardVM.canSwapMission(skippedMission) == false)

        await boardVM.swapMission(skippedMission)
        let afterSkippedAttempt = boardVM.missions.first(where: { $0.id == skippedMission.id })
        #expect(afterSkippedAttempt?.placeId == skippedMission.placeId)
        #expect(afterSkippedAttempt?.isSkipped == true)
    }

    #if DEBUG
    @Test("DEBUG 오프라인 스팟 교체 폴백은 백엔드 없이도 동일 권역 대체 장소와 갱신된 일차를 반환한다")
    func debugOfflineSwapFallbackReturnsSameRegionAlternative() throws {
        let route = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .walking,
            duration: .dayTrip,
            partySize: .duo,
            relationship: .coupleDate
        )
        let day = route.days[0]
        let targetIndex = min(1, day.stops.count - 1)
        let original = day.stops[targetIndex].place

        let result = try LocalRouteFallbackPlanner.debugOfflineSwap(
            in: day,
            transport: route.transport,
            excludedPlaceIDs: [original.id],
            targetIndex: targetIndex
        )

        #expect(result.replacedPlaceId == original.id)
        #expect(result.replacement.id != original.id)
        #expect(result.replacement.regionSlug == day.regionSlug)
        #expect(result.updatedDay.stops[targetIndex].place.id == result.replacement.id)
    }
    #endif
}

import Foundation
import Testing
@testable import TravelMission

@Suite("초기 위저드 단계 전환 & 목적지 매칭 로직")
struct TravelSetupWizardAndMatchingTests {

    private func makeViewModel() -> TravelSetupViewModel {
        TravelSetupViewModel(
            regionService: PreviewRegionAPIService(),
            routeService: PreviewRouteAPIService(),
            roomService: PreviewRoomService(),
            activeRoomStore: ActiveRoomStore.preview()
        )
    }

    @Test("위저드 5단계 전진·후진·요약 칩·완료 준비 상태가 정확히 동작한다")
    func wizardStepProgressionAndReset() {
        let vm = makeViewModel()

        #expect(vm.currentStep == .transport)
        #expect(vm.canGoBack == false)
        #expect(vm.completedStepCount == 0)
        #expect(vm.isReadyToStart == false)

        vm.selectedTransport = .publicTransit
        vm.goToNextStep()
        #expect(vm.currentStep == .duration)
        #expect(vm.isNavigatingForward == true)
        #expect(vm.canGoBack == true)
        #expect(vm.previousStepChips.map(\.step) == [.transport])

        vm.selectedDuration = .oneNightTwoDays
        vm.goToNextStep()
        #expect(vm.currentStep == .partySize)

        vm.selectedPartySize = .duo
        vm.goToNextStep()
        #expect(vm.currentStep == .relationship)

        vm.selectedRelationship = .coupleDate
        vm.goToNextStep()
        #expect(vm.currentStep == .destination)
        #expect(vm.previousStepChips.count == 4)

        vm.selectedRegion = PilotRegion.fallbackSeedRegions[1]
        #expect(vm.completedStepCount == 5)
        #expect(vm.isReadyToStart == true)

        vm.goToPreviousStep()
        #expect(vm.currentStep == .relationship)
        #expect(vm.isNavigatingForward == false)

        vm.resetAll()
        #expect(vm.currentStep == .transport)
        #expect(vm.completedStepCount == 0)
        #expect(vm.selectedRegion == nil)
        #expect(vm.isReadyToStart == false)
    }

    @Test("여행 인원 변경 시 호환되지 않는 동행 관계는 자동으로 초기화된다")
    func changingPartySizeClearsIncompatibleRelationship() {
        let vm = makeViewModel()

        vm.selectedPartySize = .duo
        vm.selectedRelationship = .coupleDate
        #expect(vm.selectedRelationship == .coupleDate)

        // 1인으로 변경하면 2인 전용 관계(.coupleDate)는 자동 해제되어야 함
        vm.selectedPartySize = .solo
        #expect(vm.selectedRelationship == nil)
        #expect(vm.availableRelationships == [.soloHealing, .soloGourmet, .soloPhotoWalk])

        // 호환되는 1인 관계 선택 후 동일 인원 유지 시 그대로 보존
        vm.selectedRelationship = .soloPhotoWalk
        vm.selectedPartySize = .solo
        #expect(vm.selectedRelationship == .soloPhotoWalk)
    }

    @Test("목적지 검색이 서울 5개 파일럿 권역명·별칭·영문 키워드를 정확히 매칭한다")
    func destinationMatchingFindsPilotRegionsByNameAndAlias() {
        let seongsu = LocalDestinationFallbackService.search(
            query: "성수",
            transport: .publicTransit,
            duration: .dayTrip,
            relationship: .coupleDate
        )
        #expect(seongsu.matchedCount >= 1)
        #expect(seongsu.matchedRegions.first?.region.slug == "seongsu-seoulforest")
        #expect(seongsu.message == nil)

        let euljiroAlias = LocalDestinationFallbackService.search(
            query: "힙지로",
            transport: .walking,
            duration: .dayTrip,
            relationship: .friendsTrip
        )
        #expect(euljiroAlias.matchedRegions.first?.region.slug == "ikseon-euljiro")

        let yeonnamEnglish = LocalDestinationFallbackService.search(
            query: "yeonnam",
            transport: .walking,
            duration: .dayTrip,
            relationship: .soloPhotoWalk
        )
        #expect(yeonnamEnglish.matchedRegions.first?.region.slug == "yeonnam-mangwon")
    }

    @Test("일치하는 목적지가 없을 때 빈 결과와 한국어 안내 문구·추천 키워드 5종을 반환한다")
    func destinationMatchingReturnsGuidanceWhenUnmatched() async {
        let vm = makeViewModel()
        vm.destinationQuery = "존재하지않는도시XYZ"

        await vm.performDestinationSearch()

        #expect(vm.searchMatchedCards.isEmpty)
        #expect(vm.searchGuidanceMessage != nil)
        #expect(vm.searchGuidanceMessage?.contains("존재하지않는도시XYZ") == true)
        #expect(vm.suggestedKeywords.count == 5)
    }

    @Test("초대 코드 정규화와 커스텀 URL 스킴·QR 페이로드 파싱이 정확히 동작한다")
    func inviteCodeSanitizationAndDeepLinkParsing() {
        #expect(TravelRoom.sanitizeInviteCode("ab-12 cd!99") == "AB12CD")

        let sampleRoom = TravelRoom(
            id: UUID(),
            inviteCode: "SEOUL1",
            regionSlug: "seochon-buam",
            regionName: "서촌·부암동",
            itinerary: LocalRouteFallbackPlanner.previewSampleRoute(),
            status: "active",
            createdAt: Date()
        )
        #expect(sampleRoom.inviteURLString == "gallae://join?code=SEOUL1")
        #expect(!sampleRoom.inviteURLString.localizedCaseInsensitiveContains("travelmission"))

        let validURL = URL(string: "gallae://join?code=seoul1")!
        #expect(TravelRoom.extractInviteCode(from: validURL) == "SEOUL1")

        let legacyURL = URL(string: "travelmission://join?code=seoul1")!
        #expect(TravelRoom.extractInviteCode(from: legacyURL) == "SEOUL1")

        let wrongSchemeURL = URL(string: "https://example.com/join?code=SEOUL1")!
        #expect(TravelRoom.extractInviteCode(from: wrongSchemeURL) == nil)

        #expect(TravelRoom.extractInviteCode(fromScannedPayload: "gallae://join?code=km72pq") == "KM72PQ")
        #expect(TravelRoom.extractInviteCode(fromScannedPayload: "travelmission://join?code=km72pq") == "KM72PQ")
        #expect(TravelRoom.extractInviteCode(fromScannedPayload: "short") == nil)
    }

    @Test("UI 노출 뱃지와 상태 문구가 개발자 내부 용어 없이 사용자 친화적 표현을 사용한다")
    func userFacingBadgesAndLabelsHideDeveloperTerminology() {
        let forbiddenTerms = ["OR-Tools", "시드", "폴백", "로컬", "Supabase", "Mock", "R2", "DEBUG", "파일럿"]

        let fallbackRoute = LocalRouteFallbackPlanner.previewSampleRoute(duration: .twoNightsThreeDays)
        let fallbackDay = fallbackRoute.days[0]
        #expect(fallbackDay.courseBadge == .curated)
        #expect(fallbackDay.courseBadge.title == "큐레이션 코스")

        let liveDay = DayRoute(
            dayNumber: fallbackDay.dayNumber,
            dayTitle: fallbackDay.dayTitle,
            regionSlug: fallbackDay.regionSlug,
            regionName: fallbackDay.regionName,
            totalDistanceKm: fallbackDay.totalDistanceKm,
            totalTravelMinutes: fallbackDay.totalTravelMinutes,
            totalStayMinutes: fallbackDay.totalStayMinutes,
            transitHopCount: fallbackDay.transitHopCount,
            solverStatus: "OPTIMAL_ORTOOLS",
            stops: fallbackDay.stops,
            routePolyline: fallbackDay.routePolyline
        )
        #expect(liveDay.courseBadge == .aiOptimized)
        #expect(liveDay.courseBadge.title == "AI 맞춤 동선")

        let uiTexts: [String] = [
            RouteCourseBadgeKind.aiOptimized.title,
            RouteCourseBadgeKind.curated.title,
            fallbackRoute.note ?? "",
            RoomConnectionMode.supabaseLive.badgeTitle,
            RoomConnectionMode.mockLocal.badgeTitle,
            RealtimeConnectionState.connecting.statusText,
            RealtimeConnectionState.connected.statusText,
            RealtimeConnectionState.reconnecting.statusText,
            RealtimeConnectionState.mockLocal.statusText,
            RealtimeConnectionState.disconnected.statusText,
            LocalMissionMediaStorage().providerName
        ]

        for text in uiTexts {
            for term in forbiddenTerms {
                #expect(
                    !text.localizedCaseInsensitiveContains(term),
                    "UI 문구 '\(text)'에 내부 용어 '\(term)'가 포함되어서는 안 됩니다."
                )
            }
        }
    }
}

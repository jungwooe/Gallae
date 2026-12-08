import Foundation
import Testing
@testable import TravelMission

@Suite("출발 시간(start_time) 동적 요청, Task 취소 및 코스 공유 포매터 검증")
struct RouteStartTimeAndShareFormatterTests {

    @Test("동선 추천 요청 모델이 start_time 필드를 snake_case JSON으로 정확히 인코딩한다")
    func recommendRequestPayloadEncodesStartTime() throws {
        let payload = RouteRecommendRequestPayload(
            regionSlug: "gyeonggi-yongin",
            transport: TransportMode.car.rawValue,
            duration: TripDuration.dayTrip.rawValue,
            partySize: PartySize.duo.rawValue,
            relationship: CompanionRelationship.coupleDate.rawValue,
            startTime: "14:00",
            variationSeed: 42,
            excludePlaceIds: ["place-a"]
        )

        let data = try JSONEncoder().encode(payload)
        let jsonObject = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )

        #expect(jsonObject["region_slug"] as? String == "gyeonggi-yongin")
        #expect(jsonObject["transport"] as? String == "car")
        #expect(jsonObject["duration"] as? String == "dayTrip")
        #expect(jsonObject["party_size"] as? String == "duo")
        #expect(jsonObject["relationship"] as? String == "coupleDate")
        #expect(jsonObject["start_time"] as? String == "14:00")
        #expect(jsonObject["variation_seed"] as? Int == 42)
        #expect(jsonObject["exclude_place_ids"] as? [String] == ["place-a"])
    }

    @Test("RouteShareFormatter가 당일 코스를 카카오톡 공유용 읽기 좋은 텍스트로 포맷팅한다")
    func routeShareFormatterFormatsDayTripCleanly() {
        let route = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .dayTrip,
            partySize: .duo,
            relationship: .coupleDate,
            startTime: "14:00"
        )

        let text = RouteShareFormatter.format(route: route, startTime: "14:00")
        let subject = RouteShareFormatter.shareSubject(for: route)

        #expect(subject.contains("[Gallae]"))
        #expect(!subject.localizedCaseInsensitiveContains("TravelMission"))
        #expect(text.contains("✨ Gallae AI 추천 동선"))
        #expect(!text.localizedCaseInsensitiveContains("TravelMission"))
        #expect(text.contains("서촌·부암동"))
        #expect(text.contains("14:00"))
        #expect(text.contains("대중교통"))
        #expect(text.contains("당일치기"))

        for stop in route.days[0].stops {
            #expect(text.contains("\(stop.arrivalTime)–\(stop.departureTime)"))
            #expect(text.contains(stop.place.name))
            #expect(text.contains(stop.place.category.title))
            #expect(text.contains(stop.place.signature))
        }
    }

    @Test("RouteShareFormatter가 다일(1박 2일 이상) 코스의 일차별 구역과 시간표를 구분해 포맷팅한다")
    func routeShareFormatterFormatsMultiDayTripWithAllDays() {
        let route = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .car,
            duration: .oneNightTwoDays,
            partySize: .smallGroup,
            relationship: .familyTrip,
            startTime: "14:00"
        )

        let text = RouteShareFormatter.format(route: route, startTime: "14:00")
        let subject = RouteShareFormatter.shareSubject(for: route)

        #expect(subject.contains("[Gallae]"))
        #expect(!subject.localizedCaseInsensitiveContains("TravelMission"))
        #expect(text.contains("✨ Gallae AI 추천 동선"))
        #expect(!text.localizedCaseInsensitiveContains("TravelMission"))
        #expect(subject.contains("1박 2일"))
        #expect(text.contains("1박 2일"))
        #expect(text.contains("자동차"))
        #expect(text.contains("1일차 · \(route.days[0].regionName)"))
        #expect(text.contains("2일차 · \(route.days[1].regionName)"))
        #expect(text.contains("14:00"))
        #expect(text.contains("10:00 출발"))

        for day in route.days {
            for stop in day.stops {
                #expect(text.contains(stop.place.name))
            }
        }
    }

    @Test("출발 시간을 연속 변경하면 이전 비동기 Task가 취소되고 최신 선택 결과만 반영된다")
    @MainActor
    func rapidStartTimeSelectionCancelsPreviousTaskAndAppliesLatest() async {
        let mockService = DelayedStartTimeRouteService()
        let initialRoute = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .dayTrip,
            startTime: "10:00"
        )
        let vm = RouteRecommendationViewModel(
            initialRoute: initialRoute,
            initialStartTime: "10:00",
            routeService: mockService,
            roomService: PreviewRoomService(),
            activeRoomStore: ActiveRoomStore.preview()
        )

        // 연속으로 11:00 -> 14:00 -> 17:00 선택
        vm.selectStartTime("11:00")
        vm.selectStartTime("14:00")
        vm.selectStartTime("17:00")

        await vm.waitForPendingStartTimeUpdate()

        #expect(vm.selectedStartTime == "17:00")
        #expect(vm.isUpdatingStartTime == false)
        #expect(vm.currentDay.stops.first?.arrivalTime == "17:00")
        #expect(mockService.completedStartTimes.last == "17:00")
    }

    #if DEBUG
    @Test("DEBUG 오프라인 폴백이 10:00 → 14:00 → 17:00 출발 시간별 타임라인과 식사 구성을 동적으로 변경한다")
    func debugFallbackAdaptsTimelineAndMealsByStartTime() {
        let morning = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .dayTrip,
            startTime: "10:00"
        )
        let afternoon = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .dayTrip,
            startTime: "14:00"
        )
        let evening = LocalRouteFallbackPlanner.previewSampleRoute(
            transport: .publicTransit,
            duration: .dayTrip,
            startTime: "17:00"
        )

        #expect(morning.days[0].stops.first?.arrivalTime == "10:00")
        #expect(morning.days[0].stops.contains(where: { $0.slotLabel == "점심 식사" }))

        #expect(afternoon.days[0].stops.first?.arrivalTime == "14:00")
        #expect(!afternoon.days[0].stops.contains(where: { $0.slotLabel == "점심 식사" }))
        #expect(afternoon.days[0].stops.contains(where: { $0.slotLabel == "저녁 식사" }))

        #expect(evening.days[0].stops.first?.arrivalTime == "17:00")
        #expect(!evening.days[0].stops.contains(where: { $0.slotLabel == "점심 식사" }))
        #expect(evening.days[0].stops.count <= 4)
    }
    #endif

    @Test("신규 서울·경기 활성 권역의 hero_image_url 디코딩과 한글 키워드 검색이 정상 동작한다")
    func expandedSeoulGyeonggiRegionDecodingAndFallbackSearch() throws {
        let json = """
        {
          "count": 2,
          "regions": [
            {
              "id": 105,
              "slug": "gyeonggi-yongin",
              "name": "용인 한국민속촌·보정동",
              "name_en": "Yongin Folk Village & Bojeong",
              "city": "경기도",
              "districts": ["경기도 용인시"],
              "summary": "한국민속촌·에버랜드와 보정동 카페거리 감성 나들이",
              "tags": ["용인", "한국민속촌"],
              "center": { "lat": 37.2588, "lng": 127.1172 },
              "is_pilot": false,
              "hero_image_url": "https://tong.visitkorea.or.kr/cms/resource/17/3559617_image2_1.jpg"
            },
            {
              "id": 106,
              "slug": "seoul-gangnam",
              "name": "강남·압구정",
              "name_en": "Gangnam & Apgujeong",
              "city": "서울특별시",
              "districts": ["서울특별시 강남구"],
              "summary": "세련된 문화 공간과 트렌디한 미식이 어우러진 도심 산책",
              "tags": ["강남", "압구정"],
              "center": { "lat": 37.5112, "lng": 127.0315 },
              "is_pilot": false,
              "hero_image_url": "https://tong.visitkorea.or.kr/cms/resource/50/3080850_image2_1.JPG"
            }
          ]
        }
        """

        let decoded = try JSONDecoder().decode(RegionListResponse.self, from: Data(json.utf8))
        #expect(decoded.count == 2)
        #expect(decoded.regions[0].heroImageURL == "https://tong.visitkorea.or.kr/cms/resource/17/3559617_image2_1.jpg")
        #expect(decoded.regions[1].heroImageURL == "https://tong.visitkorea.or.kr/cms/resource/50/3080850_image2_1.JPG")

        let yonginSearch = LocalDestinationFallbackService.search(
            query: "경기 용인",
            in: decoded.regions,
            transport: .car,
            duration: .dayTrip,
            relationship: .coupleDate
        )
        #expect(yonginSearch.matchedCount == 1)
        #expect(yonginSearch.matchedRegions.first?.region.slug == "gyeonggi-yongin")
        #expect(yonginSearch.matchedRegions.first?.resolvedHeroImageURL?.hasPrefix("https://") == true)
    }
}

@MainActor
private final class DelayedStartTimeRouteService: RoutePlanning {
    private(set) var completedStartTimes: [String] = []

    func recommendRoute(
        for configuration: TravelSetupConfiguration,
        startTime: String,
        excludePlaceIDs: [String]
    ) async throws -> RoutePlan {
        // 먼저 들어온 요청이 더 늦게 끝나도록 지연시켜 취소/경합 안전성 검증
        let delayMs: UInt64 = startTime == "17:00" ? 30 : 180
        try await Task.sleep(for: .milliseconds(delayMs))
        try Task.checkCancellation()
        completedStartTimes.append(startTime)
        return LocalRouteFallbackPlanner.recommend(for: configuration, startTime: startTime)
    }

    func swapPlace(
        in day: DayRoute,
        routeMeta: RoutePlan,
        targetIndex: Int,
        excludedPlaceIDs: [String]
    ) async throws -> RouteSwapResult {
        try LocalRouteFallbackPlanner.swap(
            in: day,
            transport: routeMeta.transport,
            excludedPlaceIDs: excludedPlaceIDs,
            targetIndex: targetIndex
        )
    }
}

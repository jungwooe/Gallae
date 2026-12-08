import Foundation

// MARK: - 0. 1화면 1선택 위저드 단계 모델

enum TravelSetupStep: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case transport = 0
    case duration = 1
    case partySize = 2
    case relationship = 3
    case destination = 4

    var id: Int { rawValue }

    var stepNumber: Int { rawValue + 1 }

    static var totalCount: Int { allCases.count }

    var remainingCount: Int {
        max(0, Self.totalCount - stepNumber)
    }

    var progress: Double {
        Double(stepNumber) / Double(Self.totalCount)
    }

    var previous: TravelSetupStep? {
        TravelSetupStep(rawValue: rawValue - 1)
    }

    var next: TravelSetupStep? {
        TravelSetupStep(rawValue: rawValue + 1)
    }

    var eyebrowLabel: String {
        switch self {
        case .transport: "STEP 01 · TRANSPORT"
        case .duration: "STEP 02 · DURATION"
        case .partySize: "STEP 03 · PARTY SIZE"
        case .relationship: "STEP 04 · COMPANION"
        case .destination: "STEP 05 · DESTINATION"
        }
    }

    var shortLabel: String {
        switch self {
        case .transport: "이동수단"
        case .duration: "기간"
        case .partySize: "인원"
        case .relationship: "동행"
        case .destination: "여행지"
        }
    }

    var headline: String {
        switch self {
        case .transport: "어떻게 이동할까요?"
        case .duration: "며칠 동안 떠나볼까요?"
        case .partySize: "몇 명이서 함께하나요?"
        case .relationship: "어떤 동행과 함께인가요?"
        case .destination: "어디로 떠나볼까요?"
        }
    }

    var guidance: String {
        switch self {
        case .transport: "주 이동 방식에 맞춰 가장 편한 동선과 주차·환승을 설계해 드려요."
        case .duration: "일정 길이에 맞춰 방문 스팟 수와 미션 페이스를 조절해요."
        case .partySize: "인원 규모에 어울리는 공간과 동행 추천을 준비할게요."
        case .relationship: "함께하는 분위기에 딱 맞는 장소와 사진 미션을 골라드려요."
        case .destination: "실제 여행지 사진 카드를 넘겨보거나 원하는 동네를 직접 입력해 보세요."
        }
    }
}

// MARK: - 1. 이동수단

enum TransportMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case car
    case publicTransit
    case walking

    var id: String { rawValue }

    nonisolated var title: String {
        switch self {
        case .car: "자동차"
        case .publicTransit: "대중교통"
        case .walking: "도보 전용"
        }
    }

    var subtitle: String {
        switch self {
        case .car: "자차·렌터카 이동"
        case .publicTransit: "버스·지하철 연계"
        case .walking: "골목 산책 중심"
        }
    }

    var iconName: String {
        switch self {
        case .car: "car.fill"
        case .publicTransit: "tram.fill"
        case .walking: "figure.walk"
        }
    }
}

// MARK: - 2. 여행 기간

enum TripDuration: String, CaseIterable, Identifiable, Codable, Sendable {
    case dayTrip
    case oneNightTwoDays
    case twoNightsThreeDays
    case fourNightsFiveDays

    var id: String { rawValue }

    nonisolated var title: String {
        switch self {
        case .dayTrip: "당일치기"
        case .oneNightTwoDays: "1박 2일"
        case .twoNightsThreeDays: "2박 3일"
        case .fourNightsFiveDays: "4박 5일"
        }
    }

    var shortCode: String {
        switch self {
        case .dayTrip: "DAY"
        case .oneNightTwoDays: "1N 2D"
        case .twoNightsThreeDays: "2N 3D"
        case .fourNightsFiveDays: "4N 5D"
        }
    }

    var subtitle: String {
        switch self {
        case .dayTrip: "가볍게 하루 코스"
        case .oneNightTwoDays: "알찬 주말 일정"
        case .twoNightsThreeDays: "여유로운 탐방"
        case .fourNightsFiveDays: "풀코스 완주"
        }
    }

    nonisolated var daysCount: Int {
        switch self {
        case .dayTrip: 1
        case .oneNightTwoDays: 2
        case .twoNightsThreeDays: 3
        case .fourNightsFiveDays: 5
        }
    }
}

// MARK: - 3. 여행 인원 및 동행 관계

enum PartySize: String, CaseIterable, Identifiable, Codable, Sendable {
    case solo
    case duo
    case smallGroup
    case largeGroup

    var id: String { rawValue }

    nonisolated var isMultiPerson: Bool {
        self != .solo
    }

    nonisolated var title: String {
        switch self {
        case .solo: "1인"
        case .duo: "2인"
        case .smallGroup: "3~5인"
        case .largeGroup: "6인 이상"
        }
    }

    var iconName: String {
        switch self {
        case .solo: "person.fill"
        case .duo: "person.2.fill"
        case .smallGroup: "person.3.fill"
        case .largeGroup: "person.3.sequence.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .solo: "나만의 속도로 자유롭게"
        case .duo: "둘이서 알차고 여유롭게"
        case .smallGroup: "여럿이 함께 즐거운 코스"
        case .largeGroup: "넉넉한 공간과 단체 활동"
        }
    }

    var availableRelationships: [CompanionRelationship] {
        switch self {
        case .solo:
            [.soloHealing, .soloGourmet, .soloPhotoWalk]
        case .duo:
            [.coupleDate, .friendsTrip, .parentsCare]
        case .smallGroup:
            [.familyTrip, .friendsGathering]
        case .largeGroup:
            [.groupSocial, .workshopMT]
        }
    }
}

enum CompanionRelationship: String, CaseIterable, Identifiable, Codable, Sendable {
    // 1인
    case soloHealing
    case soloGourmet
    case soloPhotoWalk
    // 2인
    case coupleDate
    case friendsTrip
    case parentsCare
    // 3~5인
    case familyTrip
    case friendsGathering
    // 6인 이상
    case groupSocial
    case workshopMT

    var id: String { rawValue }

    nonisolated var title: String {
        switch self {
        case .soloHealing: "혼자 힐링"
        case .soloGourmet: "혼밥·미식"
        case .soloPhotoWalk: "사진 출사"
        case .coupleDate: "연인 데이트"
        case .friendsTrip: "친구 여행"
        case .parentsCare: "부모님 효도"
        case .familyTrip: "가족 여행"
        case .friendsGathering: "친구 소모임"
        case .groupSocial: "단체 친목"
        case .workshopMT: "워크숍·MT"
        }
    }

    var subtitle: String {
        switch self {
        case .soloHealing: "조용한 산책과 휴식"
        case .soloGourmet: "로컬 맛집·카페 탐방"
        case .soloPhotoWalk: "골목 스냅·전시 산책"
        case .coupleDate: "분위기 좋은 스팟 위주"
        case .friendsTrip: "핫플·체험 미션"
        case .parentsCare: "편안하고 완만한 동선"
        case .familyTrip: "온 가족이 즐기는 코스"
        case .friendsGathering: "대화하기 좋은 아지트"
        case .groupSocial: "여럿이 즐기는 협동 미션"
        case .workshopMT: "팀빌딩·단체 활동 중심"
        }
    }

    var iconName: String {
        switch self {
        case .soloHealing: "leaf.fill"
        case .soloGourmet: "fork.knife"
        case .soloPhotoWalk: "camera.fill"
        case .coupleDate: "heart.fill"
        case .friendsTrip: "sparkles"
        case .parentsCare: "figure.walk.motion"
        case .familyTrip: "figure.2.and.child.holdinghands"
        case .friendsGathering: "cup.and.saucer.fill"
        case .groupSocial: "party.popper.fill"
        case .workshopMT: "flag.2.crossed.fill"
        }
    }
}

// MARK: - 4. 서울 5개 파일럿 권역 (Backend /api/v1/regions 스키마와 1:1 매핑)

enum RegionSelectionMode: String, CaseIterable, Identifiable, Sendable {
    case random
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .random: "랜덤 추천"
        case .manual: "직접 입력"
        }
    }

    var iconName: String {
        switch self {
        case .random: "sparkles"
        case .manual: "magnifyingglass"
        }
    }
}

nonisolated struct RegionCoordinates: Codable, Hashable, Sendable {
    let lat: Double
    let lng: Double
}

nonisolated struct PilotRegion: Identifiable, Codable, Hashable, Sendable {
    let id: Int
    let slug: String
    let name: String
    let nameEn: String
    let city: String
    let districts: [String]
    let summary: String
    let tags: [String]
    let center: RegionCoordinates
    let isPilot: Bool
    let heroImageURL: String?

    init(
        id: Int,
        slug: String,
        name: String,
        nameEn: String,
        city: String,
        districts: [String],
        summary: String,
        tags: [String],
        center: RegionCoordinates,
        isPilot: Bool,
        heroImageURL: String? = nil
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.nameEn = nameEn
        self.city = city
        self.districts = districts
        self.summary = summary
        self.tags = tags
        self.center = center
        self.isPilot = isPilot
        self.heroImageURL = heroImageURL
    }

    enum CodingKeys: String, CodingKey {
        case id
        case slug
        case name
        case nameEn = "name_en"
        case city
        case districts
        case summary
        case tags
        case center
        case isPilot = "is_pilot"
        case heroImageURL = "hero_image_url"
    }

    var districtSummary: String {
        districts.joined(separator: " · ")
    }

    var iconName: String {
        switch slug {
        case "seochon-buamdong", "gyeonggi-suwon": "building.columns.fill"
        case "seongsu-seoulforest", "gyeonggi-gapyeong", "gyeonggi-yangpyeong", "seoul-yongsan": "tree.fill"
        case "yeonnam-mangwon", "gyeonggi-paju": "leaf.fill"
        case "jamsil-songridangil", "gyeonggi-goyang", "seoul-gangnam": "water.waves"
        case "ikseon-euljiro", "gyeonggi-yongin": "moon.stars.fill"
        default: "mappin.and.ellipse"
        }
    }

    /// Preview 및 로컬 서버 미실행 시 사용할 서울 5개 핵심 파일럿 권역 시드 데이터
    static let fallbackSeedRegions: [PilotRegion] = [
        PilotRegion(
            id: 1,
            slug: "seochon-buamdong",
            name: "서촌·부암동",
            nameEn: "Seochon & Buam-dong",
            city: "서울특별시",
            districts: ["종로구 체부동", "종로구 통인동", "종로구 부암동"],
            summary: "한옥 골목과 인왕산 자락의 감성 카페·미술관이 어우러진 고즈넉한 산책 권역",
            tags: ["한옥", "골목산책", "전시", "로컬맛집"],
            center: RegionCoordinates(lat: 37.5818, lng: 126.9707),
            isPilot: true
        ),
        PilotRegion(
            id: 2,
            slug: "seongsu-seoulforest",
            name: "성수·서울숲",
            nameEn: "Seongsu & Seoul Forest",
            city: "서울특별시",
            districts: ["성동구 성수동1가", "성동구 성수동2가"],
            summary: "트렌디한 팝업스토어, 공방, 도심 속 숲이 공존하는 크리에이티브 핫플레이스",
            tags: ["팝업", "카페투어", "서울숲", "편집샵"],
            center: RegionCoordinates(lat: 37.5446, lng: 127.0442),
            isPilot: true
        ),
        PilotRegion(
            id: 3,
            slug: "yeonnam-mangwon",
            name: "연남·망원",
            nameEn: "Yeonnam & Mangwon",
            city: "서울특별시",
            districts: ["마포구 연남동", "마포구 망원동"],
            summary: "경의선숲길과 망원시장·한강공원을 잇는 개성 넘치는 소품샵과 미식 권역",
            tags: ["숲길산책", "소품샵", "시장투어", "한강"],
            center: RegionCoordinates(lat: 37.5597, lng: 126.9154),
            isPilot: true
        ),
        PilotRegion(
            id: 4,
            slug: "jamsil-songridangil",
            name: "잠실·송리단길",
            nameEn: "Jamsil & Songridan-gil",
            city: "서울특별시",
            districts: ["송파구 잠실동", "송파구 송파동", "송파구 방이동"],
            summary: "석촌호수 산책로와 감각적인 브런치·디저트 골목이 펼쳐진 도심 힐링 권역",
            tags: ["석촌호수", "디저트", "야경", "데이트"],
            center: RegionCoordinates(lat: 37.5096, lng: 127.1086),
            isPilot: true
        ),
        PilotRegion(
            id: 5,
            slug: "ikseon-euljiro",
            name: "익선동·을지로",
            nameEn: "Ikseon-dong & Euljiro",
            city: "서울특별시",
            districts: ["종로구 익선동", "중구 을지로3가", "중구 을지로4가"],
            summary: "레트로 한옥 골목과 힙지로 감성 노포·루프탑이 만나는 뉴트로 탐험 권역",
            tags: ["뉴트로", "한옥카페", "힙지로", "미식탐방"],
            center: RegionCoordinates(lat: 37.5701, lng: 126.9910),
            isPilot: true
        )
    ]
}

nonisolated struct RegionListResponse: Codable, Sendable {
    let count: Int
    let regions: [PilotRegion]
}

// MARK: - 5. 3D 랜덤 카드 후보 & 목적지 키워드 검색 모델

nonisolated struct DestinationPreviewSpot: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let category: String
    let signature: String
    let imageURL: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case category
        case signature
        case imageURL = "image_url"
    }

    var categoryLabel: String {
        switch category {
        case "cafe": "카페"
        case "restaurant": "맛집"
        default: "명소"
        }
    }

    var categoryIconName: String {
        switch category {
        case "cafe": "cup.and.saucer.fill"
        case "restaurant": "fork.knife"
        default: "building.columns.fill"
        }
    }
}

nonisolated struct DestinationCardCandidate: Identifiable, Codable, Hashable, Sendable {
    let region: PilotRegion
    let tagline: String
    let recommendationReason: String
    let heroImageURL: String?
    let accentTheme: String
    let estimatedSpotCount: Int
    let estimatedMissionCount: Int
    let estimatedDurationLabel: String
    let transportFitLabel: String
    let previewSpots: [DestinationPreviewSpot]
    let dataSource: String

    var id: String { region.slug }

    /// 백엔드 또는 오프라인 폴백 모두에서 실제 여행지 사진 URL을 보장
    var resolvedHeroImageURL: String? {
        if let heroImageURL, !heroImageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return heroImageURL
        }
        if let regionHero = region.heroImageURL, !regionHero.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return regionHero
        }
        return Self.defaultHeroImageURL(for: region.slug)
    }

    /// 서울 5개 핵심 파일럿 + 서울·경기 활성 권역의 한국관광공사 TourAPI 4.0 검증 실제 대표 사진 URL 매핑
    static func defaultHeroImageURL(for slug: String) -> String? {
        switch slug {
        case "seochon-buamdong":
            "https://tong.visitkorea.or.kr/cms/resource/98/3487598_image2_1.jpg"
        case "seongsu-seoulforest":
            "https://tong.visitkorea.or.kr/cms/resource_photo/99/3580599_image2_1.jpg"
        case "yeonnam-mangwon":
            "https://tong.visitkorea.or.kr/cms/resource/29/4067529_image2_1.jpg"
        case "jamsil-songridangil":
            "https://tong.visitkorea.or.kr/cms/resource_photo/10/2907610_image2_1.jpg"
        case "ikseon-euljiro":
            "https://tong.visitkorea.or.kr/cms/resource/54/3497254_image2_1.jpg"
        case "seoul-gangnam":
            "https://tong.visitkorea.or.kr/cms/resource/50/3080850_image2_1.JPG"
        case "seoul-yongsan":
            "https://tong.visitkorea.or.kr/cms/resource/52/3505552_image2_1.jpg"
        case "gyeonggi-yongin":
            "https://tong.visitkorea.or.kr/cms/resource/17/3559617_image2_1.jpg"
        case "gyeonggi-goyang":
            "https://tong.visitkorea.or.kr/cms/resource/44/3501444_image2_1.jpg"
        case "gyeonggi-gapyeong":
            "https://tong.visitkorea.or.kr/cms/resource/88/1939888_image2_1.jpg"
        case "gyeonggi-suwon":
            "https://tong.visitkorea.or.kr/cms/resource/72/3564572_image2_1.jpg"
        case "gyeonggi-yangpyeong":
            "https://tong.visitkorea.or.kr/cms/resource/78/2743278_image2_1.JPG"
        case "gyeonggi-paju":
            "https://tong.visitkorea.or.kr/cms/resource/89/3514189_image2_1.jpg"
        default:
            nil
        }
    }

    enum CodingKeys: String, CodingKey {
        case region
        case tagline
        case recommendationReason = "recommendation_reason"
        case heroImageURL = "hero_image_url"
        case accentTheme = "accent_theme"
        case estimatedSpotCount = "estimated_spot_count"
        case estimatedMissionCount = "estimated_mission_count"
        case estimatedDurationLabel = "estimated_duration_label"
        case transportFitLabel = "transport_fit_label"
        case previewSpots = "preview_spots"
        case dataSource = "data_source"
    }

    /// 서버 미실행·지연 시에도 3장 3D 플립 UX를 즉시 테스트할 수 있는 오프라인/시드 폴백 빌더
    static func fallbackCandidate(
        for region: PilotRegion,
        transport: TransportMode = .publicTransit,
        duration: TripDuration = .dayTrip,
        relationship: CompanionRelationship = .coupleDate
    ) -> DestinationCardCandidate {
        let seedPlaces = RoutePlace.seoulSeedPlacesByRegion[region.slug] ?? []
        var spots: [DestinationPreviewSpot] = []
        var usedIDs: Set<String> = []
        for cat in [PlaceCategory.attraction, .cafe, .restaurant] {
            if let found = seedPlaces.first(where: { $0.category == cat && !usedIDs.contains($0.id) }) {
                spots.append(
                    DestinationPreviewSpot(
                        id: found.id,
                        name: found.name,
                        category: found.category.rawValue,
                        signature: found.signature,
                        imageURL: nil
                    )
                )
                usedIDs.insert(found.id)
            }
        }
        if spots.isEmpty {
            spots = [
                DestinationPreviewSpot(
                    id: "\(region.slug)-spot-1",
                    name: "\(region.name) 대표 산책로",
                    category: "attraction",
                    signature: region.summary,
                    imageURL: nil
                ),
                DestinationPreviewSpot(
                    id: "\(region.slug)-spot-2",
                    name: "\(region.name) 로컬 로스터리 카페",
                    category: "cafe",
                    signature: "골목 감성 시그니처 커피 & 디저트",
                    imageURL: nil
                ),
                DestinationPreviewSpot(
                    id: "\(region.slug)-spot-3",
                    name: "\(region.name) 시그니처 로컬 식당",
                    category: "restaurant",
                    signature: "동행과 함께 즐기기 좋은 대표 메뉴",
                    imageURL: nil
                )
            ]
        }

        let theme: String
        let tagline: String
        switch region.slug {
        case "seochon-buamdong":
            theme = "hanokIndigo"
            tagline = "인왕산 자락 한옥 골목과 미술관 산책"
        case "seongsu-seoulforest":
            theme = "forestEmerald"
            tagline = "감각적인 팝업과 초록빛 서울숲의 하루"
        case "yeonnam-mangwon":
            theme = "sunsetCoral"
            tagline = "경의선숲길 소품샵부터 망원시장 미식까지"
        case "jamsil-songridangil":
            theme = "lakeSapphire"
            tagline = "석촌호수 윤슬과 디저트 골목 감성 코스"
        case "ikseon-euljiro":
            theme = "retroAmber"
            tagline = "레트로 한옥 골목과 힙지로 노포의 반전 매력"
        case "seoul-gangnam", "gyeonggi-goyang":
            theme = "lakeSapphire"
            tagline = region.summary
        case "seoul-yongsan", "gyeonggi-gapyeong", "gyeonggi-yangpyeong", "gyeonggi-paju":
            theme = "forestEmerald"
            tagline = region.summary
        case "gyeonggi-yongin":
            theme = "retroAmber"
            tagline = region.summary
        case "gyeonggi-suwon":
            theme = "hanokIndigo"
            tagline = region.summary
        default:
            theme = "hanokIndigo"
            tagline = region.summary
        }

        let transportFit: String
        switch transport {
        case .car:
            let carCount = seedPlaces.filter { ($0.parkingWalkMin ?? 99) <= 3 }.count
            transportFit = "주차 도보 3분 이내 스팟 \(max(carCount, 6))곳 확보"
        case .walking:
            transportFit = "도보 산책 최적 · 완만한 골목 코스"
        case .publicTransit:
            transportFit = "지하철·버스 환승 최소화 · 핵심 생활권 연계"
        }

        let durationLabel: String
        switch duration {
        case .dayTrip: durationLabel = "약 6~7시간 당일 코스"
        case .oneNightTwoDays: durationLabel = "1박 2일 주말 코스"
        case .twoNightsThreeDays: durationLabel = "2박 3일 여유 탐방"
        case .fourNightsFiveDays: durationLabel = "4박 5일 풀코스 완주"
        }

        let spotsCount = 5 * duration.daysCount
        return DestinationCardCandidate(
            region: region,
            tagline: tagline,
            recommendationReason: "\(region.name)의 매력 스팟을 \(relationship.title) 일정에 맞춰 구성했어요",
            heroImageURL: region.heroImageURL ?? defaultHeroImageURL(for: region.slug),
            accentTheme: theme,
            estimatedSpotCount: spotsCount,
            estimatedMissionCount: spotsCount,
            estimatedDurationLabel: durationLabel,
            transportFitLabel: transportFit,
            previewSpots: spots,
            dataSource: "seed_fallback"
        )
    }

    static func fallbackDeck(
        from regions: [PilotRegion] = PilotRegion.fallbackSeedRegions,
        transport: TransportMode = .publicTransit,
        duration: TripDuration = .dayTrip,
        relationship: CompanionRelationship = .coupleDate,
        excluding excludedSlugs: Set<String> = []
    ) -> [DestinationCardCandidate] {
        let source = regions.isEmpty ? PilotRegion.fallbackSeedRegions : regions
        let preferred = source.filter { !excludedSlugs.contains($0.slug) }.shuffled()
        let remaining = source.filter { excludedSlugs.contains($0.slug) }.shuffled()
        let picked = Array((preferred + remaining).prefix(3))
        return picked.map {
            fallbackCandidate(
                for: $0,
                transport: transport,
                duration: duration,
                relationship: relationship
            )
        }
    }

    #if DEBUG
    /// DEBUG 환경에서 백엔드 오프라인·지연 시에도 3장 카드 플립 UX를 즉시 검증할 수 있는 고정 목업 카드 3종
    static let debugMockCards: [DestinationCardCandidate] = [
        fallbackCandidate(
            for: PilotRegion.fallbackSeedRegions[1],
            transport: .publicTransit,
            duration: .dayTrip,
            relationship: .coupleDate
        ),
        fallbackCandidate(
            for: PilotRegion.fallbackSeedRegions[0],
            transport: .walking,
            duration: .dayTrip,
            relationship: .soloPhotoWalk
        ),
        fallbackCandidate(
            for: PilotRegion.fallbackSeedRegions[2],
            transport: .publicTransit,
            duration: .oneNightTwoDays,
            relationship: .friendsTrip
        )
    ]
    #endif
}

nonisolated struct RegionSearchResponse: Codable, Sendable {
    let query: String
    let matchedCount: Int
    let matchedRegions: [DestinationCardCandidate]
    let suggestedKeywords: [String]
    let message: String?

    enum CodingKeys: String, CodingKey {
        case query
        case matchedCount = "matched_count"
        case matchedRegions = "matched_regions"
        case suggestedKeywords = "suggested_keywords"
        case message
    }
}

nonisolated struct RandomDestinationCandidatesResponse: Codable, Sendable {
    let count: Int
    let variationSeed: Int
    let dataSource: String
    let candidates: [DestinationCardCandidate]

    enum CodingKeys: String, CodingKey {
        case count
        case variationSeed = "variation_seed"
        case dataSource = "data_source"
        case candidates
    }
}

// MARK: - 최종 선택 조건 모델

struct TravelSetupConfiguration: Identifiable, Sendable {
    let id = UUID()
    let transport: TransportMode
    let duration: TripDuration
    let partySize: PartySize
    let relationship: CompanionRelationship
    let regionSelectionMode: RegionSelectionMode
    let region: PilotRegion
}

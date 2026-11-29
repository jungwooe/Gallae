import Foundation

// MARK: - 1. 이동수단

enum TransportMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case car
    case publicTransit
    case walking

    var id: String { rawValue }

    var title: String {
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

    var title: String {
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

    var daysCount: Int {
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

    var title: String {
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

    var title: String {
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
        case .manual: "직접 선택"
        }
    }

    var iconName: String {
        switch self {
        case .random: "dice.fill"
        case .manual: "map.fill"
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
    }

    var districtSummary: String {
        districts.joined(separator: " · ")
    }

    var iconName: String {
        switch slug {
        case "seochon-buamdong": "building.columns.fill"
        case "seongsu-seoulforest": "tree.fill"
        case "yeonnam-mangwon": "leaf.fill"
        case "jamsil-songridangil": "water.waves"
        case "ikseon-euljiro": "moon.stars.fill"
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

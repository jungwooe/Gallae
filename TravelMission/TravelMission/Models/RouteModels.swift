import CoreLocation
import Foundation
import SwiftUI

// MARK: - 장소 카테고리 및 구간 이동 방식

enum PlaceCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case attraction
    case cafe
    case restaurant

    var title: String {
        switch self {
        case .attraction: "명소"
        case .cafe: "카페"
        case .restaurant: "식당"
        }
    }

    var iconName: String {
        switch self {
        case .attraction: "building.columns.fill"
        case .cafe: "cup.and.saucer.fill"
        case .restaurant: "fork.knife"
        }
    }

    var tintColor: Color {
        switch self {
        case .attraction: .accentColor
        case .cafe: .brown
        case .restaurant: .orange
        }
    }
}

enum SegmentTravelMode: String, Codable, Hashable, Sendable {
    case none
    case walk
    case transit
    case car

    var label: String {
        switch self {
        case .none: ""
        case .walk: "도보"
        case .transit: "대중교통"
        case .car: "자동차"
        }
    }

    var iconName: String {
        switch self {
        case .none: "mappin"
        case .walk: "figure.walk"
        case .transit: "tram.fill"
        case .car: "car.fill"
        }
    }
}

// MARK: - 백엔드 /api/routes/* 응답 스키마와 1:1 매핑

nonisolated struct RoutePlace: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let regionSlug: String
    let cluster: String
    let parkingWalkMin: Int?
    let parkingNote: String?
    let walkDifficulty: String?
    let operatingHours: String?
    let closedDays: [String]?
    let breakTime: String?
    let isLargeVenue: Bool?
    let name: String
    let category: PlaceCategory
    let mealSlot: String?
    let lat: Double
    let lng: Double
    let stayMinutes: Int
    let signature: String
    let description: String
    let tags: [String]
    let missionPrompts: [String]?

    init(
        id: String,
        regionSlug: String,
        cluster: String,
        parkingWalkMin: Int?,
        parkingNote: String? = nil,
        walkDifficulty: String? = nil,
        operatingHours: String? = nil,
        closedDays: [String]? = nil,
        breakTime: String? = nil,
        isLargeVenue: Bool? = nil,
        name: String,
        category: PlaceCategory,
        mealSlot: String?,
        lat: Double,
        lng: Double,
        stayMinutes: Int,
        signature: String,
        description: String,
        tags: [String],
        missionPrompts: [String]? = nil
    ) {
        self.id = id
        self.regionSlug = regionSlug
        self.cluster = cluster
        self.parkingWalkMin = parkingWalkMin
        self.parkingNote = parkingNote
        self.walkDifficulty = walkDifficulty
        self.operatingHours = operatingHours
        self.closedDays = closedDays
        self.breakTime = breakTime
        self.isLargeVenue = isLargeVenue
        self.name = name
        self.category = category
        self.mealSlot = mealSlot
        self.lat = lat
        self.lng = lng
        self.stayMinutes = stayMinutes
        self.signature = signature
        self.description = description
        self.tags = tags
        self.missionPrompts = missionPrompts
    }

    enum CodingKeys: String, CodingKey {
        case id
        case regionSlug = "region_slug"
        case cluster
        case parkingWalkMin = "parking_walk_min"
        case parkingNote = "parking_note"
        case walkDifficulty = "walk_difficulty"
        case operatingHours = "operating_hours"
        case closedDays = "closed_days"
        case breakTime = "break_time"
        case isLargeVenue = "is_large_venue"
        case name
        case category
        case mealSlot = "meal_slot"
        case lat
        case lng
        case stayMinutes = "stay_minutes"
        case signature
        case description
        case tags
        case missionPrompts = "mission_prompts"
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    var parkingBadgeText: String? {
        guard let parkingWalkMin else { return nil }
        return parkingWalkMin == 0 ? "자체 주차" : "주차 도보 \(parkingWalkMin)분"
    }

    /// 서울 5개 권역 시드 장소 (Xcode Preview 및 로컬 서버 미실행 시 다일 폴백용)
    static let seoulSeedPlacesByRegion: [String: [RoutePlace]] = [
        "seochon-buamdong": [
            RoutePlace(id: "seochon-daelim-museum", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, name: "대림미술관", category: .attraction, mealSlot: nil, lat: 37.5775, lng: 126.9735, stayMinutes: 60, signature: "현대 사진·디자인 기획전과 감각적인 주택형 전시 공간", description: "서촌 통의동 대표 미술관", tags: ["soloPhotoWalk", "coupleDate", "friendsTrip", "soloHealing", "friendsGathering"]),
            RoutePlace(id: "seochon-tongin-market", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 3, name: "통인시장", category: .attraction, mealSlot: nil, lat: 37.5806, lng: 126.9702, stayMinutes: 45, signature: "엽전 도시락 체험과 원조 기름떡볶이", description: "서촌 전통시장 골목", tags: ["soloGourmet", "friendsTrip", "familyTrip", "friendsGathering", "groupSocial", "parentsCare"]),
            RoutePlace(id: "seochon-suseongdong-valley", regionSlug: "seochon-buamdong", cluster: "seochon-north", parkingWalkMin: 5, name: "수성동 계곡", category: .attraction, mealSlot: nil, lat: 37.5815, lng: 126.9636, stayMinutes: 45, signature: "겸재 정선 그림 속 기린교와 인왕산 계곡 산책로", description: "인왕산 자락 자연 힐링 스팟", tags: ["soloHealing", "soloPhotoWalk", "parentsCare", "familyTrip", "coupleDate", "workshopMT"]),
            RoutePlace(id: "buam-yundongju-museum", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 2, name: "윤동주문학관", category: .attraction, mealSlot: nil, lat: 37.5906, lng: 126.9666, stayMinutes: 45, signature: "옛 물탱크 개조 전시실과 시인의 언덕", description: "시인의 발자취와 성곽 풍경", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "parentsCare", "familyTrip", "workshopMT"]),
            RoutePlace(id: "buam-seokpajeong-museum", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 0, name: "석파정 서울미술관", category: .attraction, mealSlot: nil, lat: 37.5934, lng: 126.9630, stayMinutes: 70, signature: "흥선대원군 별서 석파정과 근현대 미술 컬렉션", description: "고전 정원과 실내 미술 관람", tags: ["coupleDate", "parentsCare", "familyTrip", "soloPhotoWalk", "groupSocial", "workshopMT"]),
            RoutePlace(id: "seochon-staffpicks", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: nil, name: "스태픽스", category: .cafe, mealSlot: nil, lat: 37.5767, lng: 126.9682, stayMinutes: 50, signature: "은행나무 중정 테라스와 피스타치오 파운드케이크", description: "붉은 벽돌 마당 감성 카페", tags: ["soloHealing", "coupleDate", "friendsTrip", "soloPhotoWalk", "friendsGathering"]),
            RoutePlace(id: "seochon-archivist", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, name: "아키비스트 서촌", category: .cafe, mealSlot: nil, lat: 37.5787, lng: 126.9721, stayMinutes: 45, signature: "진한 크림 아인슈페너와 스페셜티 필터 커피", description: "효자동 미니멀 로스터리", tags: ["soloGourmet", "soloHealing", "coupleDate", "friendsTrip", "parentsCare"]),
            RoutePlace(id: "buam-sanmotungi-cafe", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 0, name: "산모퉁이 카페", category: .cafe, mealSlot: nil, lat: 37.5931, lng: 126.9672, stayMinutes: 55, signature: "북악산 파노라마 전망 테라스와 유자차", description: "부암동 언덕 뷰 맛집 카페", tags: ["coupleDate", "parentsCare", "familyTrip", "groupSocial", "workshopMT", "soloPhotoWalk"]),
            RoutePlace(id: "seochon-tosokchon", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 0, name: "토속촌 삼계탕", category: .restaurant, mealSlot: "both", lat: 37.5777, lng: 126.9715, stayMinutes: 60, signature: "진한 인삼·견과류 육수의 한방 삼계탕과 한옥 다이닝", description: "서촌 대표 전통 한옥 보양식", tags: ["parentsCare", "familyTrip", "groupSocial", "workshopMT", "soloGourmet"]),
            RoutePlace(id: "seochon-chebudong-janchijip", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, name: "체부동 잔치집", category: .restaurant, mealSlot: "lunch", lat: 37.5768, lng: 126.9719, stayMinutes: 50, signature: "고소한 들깨칼국수·잔치국수와 바삭한 메밀전병", description: "서촌 골목 오랜 국수 노포", tags: ["soloGourmet", "soloHealing", "friendsTrip", "coupleDate", "friendsGathering"]),
            RoutePlace(id: "buam-jahasonmandu", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 0, name: "자하손만두", category: .restaurant, mealSlot: "both", lat: 37.5924, lng: 126.9656, stayMinutes: 60, signature: "3대째 빚어내는 삼색 떡만두국과 담백한 편수", description: "부암동 서울식 손만두", tags: ["parentsCare", "familyTrip", "coupleDate", "soloGourmet", "soloHealing"]),
            RoutePlace(id: "buam-gyeyeolsa", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 3, name: "계열사", category: .restaurant, mealSlot: "dinner", lat: 37.5918, lng: 126.9647, stayMinutes: 65, signature: "바삭한 옛날 후라이드 치킨과 굵은 통감자튀김", description: "부암동 서울 3대 치킨 노포", tags: ["friendsTrip", "friendsGathering", "groupSocial", "workshopMT", "coupleDate"])
        ],
        "seongsu-seoulforest": [
            RoutePlace(id: "seongsu-seoul-forest", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 0, name: "서울숲 거울연못·사슴방사장", category: .attraction, mealSlot: nil, lat: 37.5444, lng: 127.0376, stayMinutes: 60, signature: "울창한 메타세쿼이아 길과 도심 속 거울연못 산책", description: "성수동 대표 녹지 공원", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "familyTrip", "parentsCare", "workshopMT"]),
            RoutePlace(id: "seongsu-understands", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 2, name: "언더스탠드에비뉴", category: .attraction, mealSlot: nil, lat: 37.5436, lng: 127.0402, stayMinutes: 45, signature: "컨테이너 편집샵·독립 브랜드 쇼룸과 야외 광장", description: "서울숲 입구 복합 공간", tags: ["friendsTrip", "coupleDate", "friendsGathering", "soloPhotoWalk", "groupSocial"]),
            RoutePlace(id: "seongsu-yeonmujang-popup", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, name: "연무장길 팝업 스트리트", category: .attraction, mealSlot: nil, lat: 37.5438, lng: 127.0544, stayMinutes: 65, signature: "붉은 벽돌 공장 개조 플래그십 스토어와 시즌 팝업", description: "성수 크리에이티브 도보 구간", tags: ["friendsTrip", "coupleDate", "soloPhotoWalk", "friendsGathering", "groupSocial"]),
            RoutePlace(id: "seongsu-camel-coffee", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 3, name: "센터커피 서울숲점", category: .cafe, mealSlot: nil, lat: 37.5458, lng: 127.0419, stayMinutes: 50, signature: "서울숲 뷰 통창과 스페셜티 게이샤 핸드드립", description: "공원 숲 뷰 로스터리", tags: ["soloHealing", "coupleDate", "parentsCare", "soloGourmet", "friendsTrip"]),
            RoutePlace(id: "seongsu-onion-cafe", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, name: "카페 어니언 성수", category: .cafe, mealSlot: nil, lat: 37.5448, lng: 127.0582, stayMinutes: 50, signature: "인더스트리얼 베이커리 공간과 팡도르", description: "금속공장 개조 성수 랜드마크", tags: ["friendsTrip", "coupleDate", "familyTrip", "groupSocial", "workshopMT"]),
            RoutePlace(id: "seongsu-halmae-recipe", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 2, name: "할머니의 레시피", category: .restaurant, mealSlot: "lunch", lat: 37.5455, lng: 127.0412, stayMinutes: 55, signature: "숨뼈국·쌈밥 정식과 정갈한 가정식 반찬", description: "서울숲 따뜻한 한식 한 상", tags: ["parentsCare", "familyTrip", "soloGourmet", "coupleDate", "soloHealing"]),
            RoutePlace(id: "seongsu-somunnan-gamjatang", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 0, name: "소문난 성수 감자탕", category: .restaurant, mealSlot: "both", lat: 37.5428, lng: 127.0546, stayMinutes: 60, signature: "깊고 칼칼한 등뼈 육수와 볶음밥 마무리", description: "성수동 대표 로컬 맛집", tags: ["friendsTrip", "friendsGathering", "groupSocial", "workshopMT", "soloGourmet"]),
            RoutePlace(id: "seongsu-ddarokukbap-bistro", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, name: "성수 다락", category: .restaurant, mealSlot: "dinner", lat: 37.5451, lng: 127.0556, stayMinutes: 65, signature: "폭신한 다락 오므라이스와 매콤 크림 파스타", description: "아늑한 성수 양식 비스트로", tags: ["coupleDate", "friendsTrip", "friendsGathering", "familyTrip"])
        ],
        "yeonnam-mangwon": [
            RoutePlace(id: "yeonnam-forest-park", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, name: "경의선숲길 연트럴파크", category: .attraction, mealSlot: nil, lat: 37.5612, lng: 126.9245, stayMinutes: 50, signature: "도심 철길 공원 산책로와 독립 서점·소품샵 거리", description: "연남동 대표 로컬 산책 코스", tags: ["soloHealing", "coupleDate", "friendsTrip", "soloPhotoWalk", "familyTrip"]),
            RoutePlace(id: "yeonnam-dongjin-market", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 3, name: "동진시장 공방 골목", category: .attraction, mealSlot: nil, lat: 37.5625, lng: 126.9258, stayMinutes: 45, signature: "핸드메이드 소품샵과 로컬 작가 아틀리에", description: "경의선숲길 인접 공방 골목", tags: ["friendsTrip", "coupleDate", "soloPhotoWalk", "friendsGathering"]),
            RoutePlace(id: "mangwon-traditional-market", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 0, name: "망원시장 & 망리단길", category: .attraction, mealSlot: nil, lat: 37.5565, lng: 126.9061, stayMinutes: 60, signature: "닭강정·고로케 시장 투어와 아기자기한 소품샵", description: "재래시장 간식과 망리단길", tags: ["soloGourmet", "friendsTrip", "familyTrip", "groupSocial", "parentsCare", "workshopMT"]),
            RoutePlace(id: "yeonnam-layered-cafe", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, name: "카페 레이어드 연남", category: .cafe, mealSlot: nil, lat: 37.5628, lng: 126.9242, stayMinutes: 50, signature: "유럽 빈티지 주택 인테리어와 스콘·당근케이크", description: "연남동 대표 디저트 카페", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "friendsGathering"]),
            RoutePlace(id: "mangwon-hangang-cafe", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 0, name: "망원한강공원 리버뷰 카페", category: .cafe, mealSlot: nil, lat: 37.5554, lng: 126.8998, stayMinutes: 55, signature: "노을 지는 한강 파노라마 뷰와 시그니처 라떼", description: "망원 강변 노을 휴식처", tags: ["soloHealing", "coupleDate", "parentsCare", "familyTrip", "groupSocial"]),
            RoutePlace(id: "yeonnam-sopoong-noodle", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, name: "하하 연남 본점", category: .restaurant, mealSlot: "lunch", lat: 37.5618, lng: 126.9261, stayMinutes: 55, signature: "바삭한 가지볶음과 수제 군만두·짜장면", description: "연남동 화교 거리 중식 맛집", tags: ["soloGourmet", "friendsTrip", "familyTrip", "parentsCare", "groupSocial"]),
            RoutePlace(id: "mangwon-soondae-guk", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 1, name: "망원 즉석우동 돈까스", category: .restaurant, mealSlot: "both", lat: 37.5562, lng: 126.9082, stayMinutes: 50, signature: "얼큰한 즉석 수타 우동과 바삭한 왕돈까스", description: "망원동 현지인 가성비 노포", tags: ["soloGourmet", "friendsTrip", "familyTrip", "friendsGathering"]),
            RoutePlace(id: "mangwon-bistro-dinner", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 2, name: "주오일식당 망원", category: .restaurant, mealSlot: "dinner", lat: 37.5569, lng: 126.9052, stayMinutes: 65, signature: "시그니처 치킨 커리와 로제 파스타 플레이트", description: "망리단길 저녁 감성 키친", tags: ["coupleDate", "friendsTrip", "friendsGathering", "workshopMT"])
        ],
        "jamsil-songridangil": [
            RoutePlace(id: "jamsil-seokchon-lake", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 0, name: "석촌호수 동호 산책로", category: .attraction, mealSlot: nil, lat: 37.5103, lng: 127.1059, stayMinutes: 55, signature: "호수 수변 데크와 도심 스카이라인 포토존", description: "잠실 대표 호수 산책 명소", tags: ["soloHealing", "coupleDate", "familyTrip", "parentsCare", "soloPhotoWalk"]),
            RoutePlace(id: "jamsil-museum-of-art", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, name: "롯데뮤지엄 & 서울스카이", category: .attraction, mealSlot: nil, lat: 37.5131, lng: 127.1025, stayMinutes: 70, signature: "현대미술 대형 전시와 123층 서울 파노라마 전망", description: "잠실 전시·전망 랜드마크", tags: ["coupleDate", "familyTrip", "parentsCare", "groupSocial", "workshopMT"]),
            RoutePlace(id: "jamsil-olympic-park", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 0, name: "소마미술관 & 몽촌토성", category: .attraction, mealSlot: nil, lat: 37.5159, lng: 127.1156, stayMinutes: 65, signature: "나홀로나무 초원과 야외 조각 공원 산책", description: "잔디 언덕과 미술 전시 힐링", tags: ["soloHealing", "soloPhotoWalk", "familyTrip", "parentsCare", "workshopMT"]),
            RoutePlace(id: "songridangil-knotted", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, name: "카페 페퍼 송리단길", category: .cafe, mealSlot: nil, lat: 37.5091, lng: 127.1082, stayMinutes: 50, signature: "글루텐프리 수제 파이와 아늑한 우드 인테리어", description: "송리단길 인기 디저트 카페", tags: ["coupleDate", "friendsTrip", "soloHealing", "friendsGathering"]),
            RoutePlace(id: "jamsil-lounge-cafe", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, name: "블루보틀 잠실 카페", category: .cafe, mealSlot: nil, lat: 37.5135, lng: 127.1038, stayMinutes: 45, signature: "싱글 오리진 푸어오버와 뉴올리언스 라떼", description: "미니멀 스페셜티 로스터리", tags: ["soloGourmet", "coupleDate", "parentsCare", "friendsTrip"]),
            RoutePlace(id: "songridangil-godit", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, name: "갓잇 송리단길", category: .restaurant, mealSlot: "lunch", lat: 37.5095, lng: 127.1074, stayMinutes: 55, signature: "직화 파히타 플래터와 쉬림프 타코", description: "송리단길 멕시칸 점심 다이닝", tags: ["friendsTrip", "coupleDate", "friendsGathering", "familyTrip"]),
            RoutePlace(id: "songridangil-manpuku", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, name: "만푸쿠 잠실", category: .restaurant, mealSlot: "both", lat: 37.5086, lng: 127.1091, stayMinutes: 55, signature: "두툼한 연어 뱃살 덮밥과 정갈한 일식 정식", description: "송리단길 대표 덮밥 전문점", tags: ["soloGourmet", "coupleDate", "parentsCare", "familyTrip"]),
            RoutePlace(id: "jamsil-hanwoo-bistro", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, name: "석촌호수 다이닝 123", category: .restaurant, mealSlot: "dinner", lat: 37.5125, lng: 127.1030, stayMinutes: 70, signature: "석촌호수 야경 뷰 스테이크와 트러플 리조또", description: "잠실 야경 저녁 다이닝", tags: ["coupleDate", "parentsCare", "familyTrip", "groupSocial", "workshopMT"])
        ],
        "ikseon-euljiro": [
            RoutePlace(id: "ikseon-hanok-alley", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, name: "익선동 한옥거리", category: .attraction, mealSlot: nil, lat: 37.5743, lng: 126.9898, stayMinutes: 50, signature: "100년 한옥 골목과 레트로 공방·부티크 샵", description: "서울 대표 뉴트로 한옥 골목", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "soloHealing", "familyTrip"]),
            RoutePlace(id: "ikseon-jongmyo-walk", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 1, name: "종묘 돌담길 & 순라길", category: .attraction, mealSlot: nil, lat: 37.5746, lng: 126.9922, stayMinutes: 45, signature: "유네스코 세계유산 종묘 외곽의 고즈넉한 돌담 산책", description: "서순라길 주얼리 공방 거리", tags: ["soloHealing", "parentsCare", "coupleDate", "soloPhotoWalk"]),
            RoutePlace(id: "euljiro-sewoon-plaza", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 0, name: "세운상가 & 다시세운 옥상전망대", category: .attraction, mealSlot: nil, lat: 37.5688, lng: 126.9951, stayMinutes: 50, signature: "남산과 종묘가 한눈에 들어오는 도심 옥상 전망대", description: "레트로 전자상가·힙지로 전망대", tags: ["soloPhotoWalk", "friendsTrip", "groupSocial", "workshopMT", "friendsGathering"]),
            RoutePlace(id: "ikseon-cheongsudang", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, name: "청수당 익선", category: .cafe, mealSlot: nil, lat: 37.5740, lng: 126.9896, stayMinutes: 50, signature: "대나무 연못 정원과 스톤 드립 커피·수플레 카스텔라", description: "익선동 대표 정원 카페", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "parentsCare", "soloHealing"]),
            RoutePlace(id: "euljiro-horangii-coffee", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 1, name: "호랑이 커피 대림상가", category: .cafe, mealSlot: nil, lat: 37.5675, lng: 126.9952, stayMinutes: 40, signature: "달콤하고 묵직한 호랑이 라떼와 후르츠 산도", description: "을지로 보행데크 로컬 커피바", tags: ["soloGourmet", "friendsTrip", "coupleDate", "friendsGathering"]),
            RoutePlace(id: "ikseon-changsudang-kitchen", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, name: "익선동 온천집", category: .restaurant, mealSlot: "lunch", lat: 37.5738, lng: 126.9901, stayMinutes: 55, signature: "편백나무 찜과 1인 샤브샤브 정식", description: "한옥 마당 따뜻한 점심 식사", tags: ["coupleDate", "parentsCare", "familyTrip", "soloGourmet"]),
            RoutePlace(id: "euljiro-eulji-myeonok", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 2, name: "을지로 보석·노포 국수집", category: .restaurant, mealSlot: "both", lat: 37.5672, lng: 126.9938, stayMinutes: 55, signature: "깊은 육수의 평양냉면과 수육·제육 한 접시", description: "을지로 오래된 노포 미식", tags: ["soloGourmet", "parentsCare", "familyTrip", "friendsGathering"]),
            RoutePlace(id: "euljiro-manseon-hof", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 2, name: "을지로 노가리 골목 다이닝", category: .restaurant, mealSlot: "dinner", lat: 37.5666, lng: 126.9924, stayMinutes: 65, signature: "숯불 마늘 통닭과 바삭한 먹태·생맥주", description: "을지로3가 야장 감성 저녁", tags: ["friendsTrip", "friendsGathering", "groupSocial", "workshopMT", "coupleDate"])
        ]
    ]
}

nonisolated struct RouteCoordinatePoint: Codable, Hashable, Sendable {
    let lat: Double
    let lng: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }
}

nonisolated struct RouteStopItem: Identifiable, Codable, Hashable, Sendable {
    let order: Int
    let place: RoutePlace
    let arrivalTime: String
    let departureTime: String
    let travelMinutesFromPrev: Int
    let distanceKmFromPrev: Double
    let travelModeFromPrev: SegmentTravelMode
    let slotLabel: String
    let recommendedMission: String?

    init(
        order: Int,
        place: RoutePlace,
        arrivalTime: String,
        departureTime: String,
        travelMinutesFromPrev: Int,
        distanceKmFromPrev: Double,
        travelModeFromPrev: SegmentTravelMode,
        slotLabel: String,
        recommendedMission: String? = nil
    ) {
        self.order = order
        self.place = place
        self.arrivalTime = arrivalTime
        self.departureTime = departureTime
        self.travelMinutesFromPrev = travelMinutesFromPrev
        self.distanceKmFromPrev = distanceKmFromPrev
        self.travelModeFromPrev = travelModeFromPrev
        self.slotLabel = slotLabel
        self.recommendedMission = recommendedMission
    }

    var id: String { "\(order)-\(place.id)" }

    enum CodingKeys: String, CodingKey {
        case order
        case place
        case arrivalTime = "arrival_time"
        case departureTime = "departure_time"
        case travelMinutesFromPrev = "travel_minutes_from_prev"
        case distanceKmFromPrev = "distance_km_from_prev"
        case travelModeFromPrev = "travel_mode_from_prev"
        case slotLabel = "slot_label"
        case recommendedMission = "recommended_mission"
    }
}

nonisolated struct DayRoute: Identifiable, Codable, Hashable, Sendable {
    let dayNumber: Int
    let dayTitle: String
    let regionSlug: String
    let regionName: String
    let totalDistanceKm: Double
    let totalTravelMinutes: Int
    let totalStayMinutes: Int
    let transitHopCount: Int
    let solverStatus: String
    let stops: [RouteStopItem]
    let routePolyline: [RouteCoordinatePoint]

    var id: String {
        "day-\(dayNumber)-\(stops.map(\.place.id).joined(separator: "-"))"
    }

    enum CodingKeys: String, CodingKey {
        case dayNumber = "day_number"
        case dayTitle = "day_title"
        case regionSlug = "region_slug"
        case regionName = "region_name"
        case totalDistanceKm = "total_distance_km"
        case totalTravelMinutes = "total_travel_minutes"
        case totalStayMinutes = "total_stay_minutes"
        case transitHopCount = "transit_hop_count"
        case solverStatus = "solver_status"
        case stops
        case routePolyline = "route_polyline"
    }

    var polylineCoordinates: [CLLocationCoordinate2D] {
        routePolyline.map(\.coordinate)
    }
}

nonisolated struct RoutePlan: Identifiable, Codable, Hashable, Sendable {
    let regionSlug: String
    let regionName: String
    let transport: TransportMode
    let duration: TripDuration
    let partySize: PartySize
    let relationship: String
    let totalDays: Int
    let totalDistanceKm: Double
    let totalTravelMinutes: Int
    let totalStayMinutes: Int
    let solverStatus: String
    let note: String?
    let days: [DayRoute]

    var id: String {
        "\(regionSlug)-\(totalDays)-\(days.map(\.id).joined(separator: "|"))"
    }

    enum CodingKeys: String, CodingKey {
        case regionSlug = "region_slug"
        case regionName = "region_name"
        case transport
        case duration
        case partySize = "party_size"
        case relationship
        case totalDays = "total_days"
        case totalDistanceKm = "total_distance_km"
        case totalTravelMinutes = "total_travel_minutes"
        case totalStayMinutes = "total_stay_minutes"
        case solverStatus = "solver_status"
        case note
        case days
    }

    @MainActor
    var relationshipDisplayTitle: String {
        CompanionRelationship(rawValue: relationship)?.title ?? relationship
    }

    @MainActor
    var conditionSummary: String {
        "\(transport.title) · \(duration.title) · \(partySize.title) \(relationshipDisplayTitle)"
    }

    func replacingDay(at index: Int, with updatedDay: DayRoute) -> RoutePlan {
        guard days.indices.contains(index) else { return self }
        var newDays = days
        newDays[index] = updatedDay
        let totalDist = (newDays.reduce(0.0) { $0 + $1.totalDistanceKm } * 100).rounded() / 100
        let totalTravel = newDays.reduce(0) { $0 + $1.totalTravelMinutes }
        let totalStay = newDays.reduce(0) { $0 + $1.totalStayMinutes }

        return RoutePlan(
            regionSlug: regionSlug,
            regionName: regionName,
            transport: transport,
            duration: duration,
            partySize: partySize,
            relationship: relationship,
            totalDays: totalDays,
            totalDistanceKm: totalDist,
            totalTravelMinutes: totalTravel,
            totalStayMinutes: totalStay,
            solverStatus: updatedDay.solverStatus,
            note: note,
            days: newDays
        )
    }
}

nonisolated struct SwapCandidateItem: Identifiable, Codable, Hashable, Sendable {
    let place: RoutePlace
    let detourKm: Double
    let reason: String

    var id: String { place.id }

    enum CodingKeys: String, CodingKey {
        case place
        case detourKm = "detour_km"
        case reason
    }
}

nonisolated struct RouteSwapResult: Codable, Hashable, Sendable {
    let dayNumber: Int
    let replacedPlaceId: String
    let replacement: RoutePlace
    let candidates: [SwapCandidateItem]
    let updatedDay: DayRoute

    enum CodingKeys: String, CodingKey {
        case dayNumber = "day_number"
        case replacedPlaceId = "replaced_place_id"
        case replacement
        case candidates
        case updatedDay = "updated_day"
    }
}

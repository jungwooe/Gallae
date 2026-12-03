import CoreLocation
import Foundation
import SwiftUI

// MARK: - 장소 카테고리 및 구간 이동 방식

enum PlaceCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case attraction
    case cafe
    case restaurant

    nonisolated var title: String {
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

enum WalkDifficultyLevel: String, Codable, Hashable, Sendable {
    case easy
    case moderate
    case hill

    var badgeTitle: String {
        switch self {
        case .easy: "평지 도보"
        case .moderate: "완만한 골목"
        case .hill: "언덕·계단"
        }
    }

    var detailDescription: String {
        switch self {
        case .easy: "평탄한 길로 누구나 편하게 걸을 수 있어요"
        case .moderate: "완만한 골목길을 따라 여유롭게 이동해요"
        case .hill: "언덕과 계단 구간이 있어 편한 신발을 추천해요"
        }
    }

    var iconName: String {
        switch self {
        case .easy: "figure.walk"
        case .moderate: "figure.walk.motion"
        case .hill: "figure.hiking"
        }
    }

    var tintColor: Color {
        switch self {
        case .easy: .green
        case .moderate: .teal
        case .hill: .orange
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

    var parkingStatusBadgeText: String {
        guard let parkingWalkMin else { return "주차 불가" }
        return parkingWalkMin == 0 ? "자체 주차" : "주차 도보 \(parkingWalkMin)분"
    }

    var parkingDetailText: String {
        if let note = parkingNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note
        }
        guard let parkingWalkMin else { return "전용 주차장 없음 · 대중교통 또는 도보 이용 권장" }
        return parkingWalkMin == 0 ? "자체 주차장 이용 가능" : "인근 공영주차장 도보 \(parkingWalkMin)분"
    }

    var parkingTintColor: Color {
        guard let parkingWalkMin else { return .orange }
        if parkingWalkMin == 0 { return .green }
        return parkingWalkMin <= 3 ? .blue : .orange
    }

    var resolvedWalkDifficulty: WalkDifficultyLevel? {
        guard let raw = walkDifficulty?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return WalkDifficultyLevel(rawValue: raw)
    }

    var operatingHoursCompactText: String? {
        guard let raw = operatingHours?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw == "00:00-24:00" {
            return "24시간 개방"
        }
        return raw
    }

    var operatingHoursDetailText: String {
        guard let compact = operatingHoursCompactText else { return "현장 운영 시간 확인 필요" }
        return compact == "24시간 개방" ? "상시 개방 (24시간)" : "매일 \(compact)"
    }

    var closedDaysBadgeText: String? {
        guard let days = closedDays, !days.isEmpty else { return nil }
        return "\(days.joined(separator: "·"))요일 휴무"
    }

    var closedDaysDetailText: String {
        guard let days = closedDays, !days.isEmpty else { return "연중무휴 (정기 휴무 없음)" }
        return "매주 \(days.joined(separator: "·"))요일 정기 휴무"
    }

    var breakTimeBadgeText: String? {
        guard let raw = breakTime?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return "브레이크 \(raw)"
    }

    var breakTimeDetailText: String? {
        guard let raw = breakTime?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return raw
    }

    static func seedPlace(by id: String) -> RoutePlace? {
        for places in seoulSeedPlacesByRegion.values {
            if let found = places.first(where: { $0.id == id }) {
                return found
            }
        }
        return nil
    }

    /// 서울 5개 권역 자체 시드 장소 62개 (영업시간·휴무·브레이크타임·도보 난이도·주차 안내 포함)
    static let seoulSeedPlacesByRegion: [String: [RoutePlace]] = [
        "seochon-buamdong": [
            RoutePlace(id: "seochon-daelim-museum", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, parkingNote: "인근 통의동 공영주차장 도보 2분 (주차 공간 협소)", walkDifficulty: "easy", operatingHours: "11:00-19:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "대림미술관", category: .attraction, mealSlot: nil, lat: 37.5775, lng: 126.9735, stayMinutes: 60, signature: "현대 사진·디자인 기획전과 감각적인 주택형 전시 공간", description: "서촌 통의동 골목 안쪽에서 일상 예술 전시를 즐길 수 있는 대표 미술관", tags: ["soloPhotoWalk", "coupleDate", "friendsTrip", "soloHealing", "friendsGathering"], missionPrompts: ["대림미술관 스테인드글라스 파사드 앞에서 동행자와 시선 교차 포즈 인증샷 남기기", "미술관 입구 포스터 월 앞에서 전시 작품처럼 정지 포즈 한 컷 찍기", "통의동 골목 벽돌 담장과 미술관 외관이 함께 보이게 감성 스냅 촬영하기"]),
            RoutePlace(id: "seochon-tongin-market", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 3, parkingNote: "신교공영주차장 도보 3분", walkDifficulty: "easy", operatingHours: "09:00-20:00", closedDays: ["일"], breakTime: nil, isLargeVenue: true, name: "통인시장", category: .attraction, mealSlot: nil, lat: 37.5806, lng: 126.9702, stayMinutes: 45, signature: "엽전 도시락 체험과 원조 기름떡볶이", description: "정겨운 서촌 전통시장 골목을 걸으며 먹거리 미션을 즐기기 좋은 명소", tags: ["soloGourmet", "friendsTrip", "familyTrip", "friendsGathering", "groupSocial", "parentsCare"], missionPrompts: ["엽전 도시락에 서로 추천한 시장 반찬을 담고 뚜껑 열기 직전 클로즈업 샷 찍기", "원조 기름떡볶이 빨간 양념이 반짝이는 한 젓가락 인증샷 남기기", "통인시장 아케이드 간판 아래서 양손 가득 시장 간식 들고 브이 포즈 찍기"]),
            RoutePlace(id: "seochon-suseongdong-valley", regionSlug: "seochon-buamdong", cluster: "seochon-north", parkingWalkMin: 5, parkingNote: "옥인동 마을버스 종점 인근 골목 (자차 진입 비추천, 도보·버스 권장)", walkDifficulty: "moderate", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "수성동 계곡", category: .attraction, mealSlot: nil, lat: 37.5815, lng: 126.9636, stayMinutes: 45, signature: "겸재 정선 그림 속 기린교와 인왕산 계곡 산책로", description: "서촌 꼭대기 인왕산 자락에 숨어 있는 고즈넉한 자연 힐링 스팟", tags: ["soloHealing", "soloPhotoWalk", "parentsCare", "familyTrip", "coupleDate", "workshopMT"], missionPrompts: ["돌다리 기린교 위에서 인왕산 바위 능선이 배경으로 들어오게 풍경 인증샷 찍기", "계곡 바위와 소나무 사이로 스며드는 햇빛을 담아 진경산수화 무드 한 컷 남기기", "수성동 계곡 안내판과 돌계단이 함께 보이는 산책 완주 셀카 찍기"]),
            RoutePlace(id: "seochon-park-nosu-museum", regionSlug: "seochon-buamdong", cluster: "seochon-north", parkingWalkMin: 3, parkingNote: "옥인길 공영주차장 도보 3분 (골목 폭 협소)", walkDifficulty: "moderate", operatingHours: "10:00-18:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "종로구립 박노수미술관", category: .attraction, mealSlot: nil, lat: 37.5811, lng: 126.9678, stayMinutes: 45, signature: "붉은 벽돌 절충식 가옥과 수석·정원이 어우러진 화가의 집", description: "1930년대 서촌 근대 가옥의 정취와 한국화 작품을 함께 만나는 숨은 명소", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "parentsCare", "familyTrip"], missionPrompts: ["붉은 벽돌 근대 가옥 현관과 푸른 정원이 한 프레임에 담기게 인증샷 찍기", "박노수미술관 뒷뜰 산책로에서 서촌 기와 지붕 풍경 배경으로 스냅 남기기"]),
            RoutePlace(id: "buam-yundongju-museum", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 2, parkingNote: "청운공원 공영주차장 도보 2분", walkDifficulty: "hill", operatingHours: "10:00-18:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "윤동주문학관", category: .attraction, mealSlot: nil, lat: 37.5906, lng: 126.9666, stayMinutes: 45, signature: "옛 물탱크를 개조한 열린 우물 전시실과 시인의 언덕", description: "인왕산 자락에서 시인의 발자취와 서울 성곽 풍경을 함께 만나는 공간", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "parentsCare", "familyTrip", "workshopMT"], missionPrompts: ["윤동주문학관 흰 외벽과 인왕산 성곽이 함께 보이는 감성 뒷모습 샷 찍기", "시인의 언덕에서 서울 도심 하늘이 절반 이상 들어오게 와이드 인증샷 남기기", "문학관 입구 시비 앞에서 손으로 하늘을 가리키는 포즈 한 컷 찍기"]),
            RoutePlace(id: "buam-seokpajeong-museum", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 0, parkingNote: "미술관 자체 주차장 보유 (관람객 무료/할인 주차)", walkDifficulty: "moderate", operatingHours: "10:00-18:00", closedDays: ["월", "화"], breakTime: nil, isLargeVenue: true, name: "석파정 서울미술관", category: .attraction, mealSlot: nil, lat: 37.5934, lng: 126.963, stayMinutes: 70, signature: "흥선대원군 별서 석파정 한옥 정원과 근현대 미술 컬렉션", description: "고전 정원 산책과 실내 미술 관람을 한 번에 누리는 부암동 대표 명소", tags: ["coupleDate", "parentsCare", "familyTrip", "soloPhotoWalk", "groupSocial", "workshopMT"], missionPrompts: ["석파정 너럭바위와 천세송 소나무가 함께 보이게 가장 고즈넉한 베스트 컷 찍기", "한옥 정자 처마 아래서 창틀 프레임처럼 풍경을 담아 인증샷 남기기", "석파정 돌계단 길에서 계절 색감이 살아나는 산책 스냅 촬영하기"]),
            RoutePlace(id: "seochon-staffpicks", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: nil, parkingNote: "사직동 막다른 골목 위치 · 주차 불가 (경복궁역 도보 추천)", walkDifficulty: "easy", operatingHours: "10:00-21:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "스태픽스", category: .cafe, mealSlot: nil, lat: 37.5767, lng: 126.9682, stayMinutes: 50, signature: "은행나무 중정 테라스와 피스타치오 파운드케이크", description: "사직동 골목 붉은 벽돌 마당에서 여유롭게 쉬어가는 감성 카페", tags: ["soloHealing", "coupleDate", "friendsTrip", "soloPhotoWalk", "friendsGathering"], missionPrompts: ["은행나무 중정 테라스 테이블 위에서 파운드케이크와 음료 항공 샷 찍기", "붉은 벽돌 마당 배경으로 커피잔 들고 여유로운 오후 한 컷 남기기"]),
            RoutePlace(id: "seochon-archivist", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, parkingNote: "효자동 인근 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "아키비스트 서촌", category: .cafe, mealSlot: nil, lat: 37.5787, lng: 126.9721, stayMinutes: 45, signature: "진한 크림 아인슈페너와 스페셜티 필터 커피", description: "효자동 골목의 미니멀한 공간에서 커피 한 잔으로 재충전하는 로스터리", tags: ["soloGourmet", "soloHealing", "coupleDate", "friendsTrip", "parentsCare"], missionPrompts: ["아인슈페너 쫀쫀한 크림이 사라지기 전에 짠! 건배 샷 남기기", "미니멀한 바 테이블 위 커피 잔과 영수증·소품으로 감성 컷 찍기"]),
            RoutePlace(id: "seochon-boan1942-cafe", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, parkingNote: "통의동 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "보안1942 책방·카페", category: .cafe, mealSlot: nil, lat: 37.5772, lng: 126.9739, stayMinutes: 50, signature: "옛 보안여관 복합문화공간 속 독립 서적과 핸드드립 커피", description: "문학사의 흔적이 남은 통의동 골목에서 전시·책·커피를 함께 즐기는 공간", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "friendsTrip"], missionPrompts: ["보안1942 서가 앞에서 오늘 마음에 든 책 표지와 커피잔을 함께 담아 찍기", "통의동 붉은 벽돌 여관 외관 앞에서 문학 산책 인증샷 남기기"]),
            RoutePlace(id: "buam-sanmotungi-cafe", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 0, parkingNote: "카페 전용 주차장 보유 (언덕길 운전 주의)", walkDifficulty: "hill", operatingHours: "11:00-20:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "산모퉁이 카페", category: .cafe, mealSlot: nil, lat: 37.5931, lng: 126.9672, stayMinutes: 55, signature: "북악산 파노라마 전망 테라스와 유자차·핸드드립", description: "부암동 언덕 위에서 인왕산과 성곽 능선을 내려다보는 뷰 맛집 카페", tags: ["coupleDate", "parentsCare", "familyTrip", "groupSocial", "workshopMT", "soloPhotoWalk"], missionPrompts: ["북악산 파노라마 전망 테라스에서 서울 성곽을 배경으로 커피잔 건배 샷 찍기", "노란 외벽과 산 능선이 한눈에 보이는 포토존에서 여행 인증샷 남기기"]),
            RoutePlace(id: "seochon-tosokchon", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 0, parkingNote: "식당 전용 주차장 보유 (발렛 지원)", walkDifficulty: "easy", operatingHours: "10:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "토속촌 삼계탕", category: .restaurant, mealSlot: "both", lat: 37.5777, lng: 126.9715, stayMinutes: 60, signature: "진한 인삼·견과류 육수의 한방 삼계탕과 한옥 다이닝", description: "서촌을 대표하는 넓은 전통 한옥에서 즐기는 든든한 보양식 한 끼", tags: ["parentsCare", "familyTrip", "groupSocial", "workshopMT", "soloGourmet"], missionPrompts: ["보글보글 끓는 삼계탕 뚝배기와 인삼주 잔을 나란히 담아 보양 인증샷 찍기", "전통 한옥 중정 앞에서 식사 전후 든든한 미소 인증샷 남기기"]),
            RoutePlace(id: "seochon-chebudong-janchijip", regionSlug: "seochon-buamdong", cluster: "seochon-south", parkingWalkMin: 2, parkingNote: "경복궁역 인근 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:30", closedDays: [], breakTime: nil, isLargeVenue: false, name: "체부동 잔치집", category: .restaurant, mealSlot: "lunch", lat: 37.5768, lng: 126.9719, stayMinutes: 50, signature: "고소한 들깨칼국수·잔치국수와 바삭한 메밀전병", description: "가볍고 담백하게 즐기기 좋은 서촌 골목의 오랜 국수·전 노포", tags: ["soloGourmet", "soloHealing", "friendsTrip", "coupleDate", "friendsGathering"], missionPrompts: ["김이 모락모락 나는 들깨칼국수와 메밀전병 한 상 항공 샷 찍기", "노포 감성 가득한 테이블에서 젓가락 들기 직전 설렘 컷 남기기"]),
            RoutePlace(id: "buam-jahasonmandu", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 0, parkingNote: "식당 건물 자체 주차장 보유", walkDifficulty: "hill", operatingHours: "11:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "자하손만두", category: .restaurant, mealSlot: "both", lat: 37.5924, lng: 126.9656, stayMinutes: 60, signature: "3대째 빚어내는 삼색 떡만두국과 담백한 편수", description: "부암동 언덕길에서 정갈한 서울식 손만두를 맛보는 미쉐린 빕구르망 식당", tags: ["parentsCare", "familyTrip", "coupleDate", "soloGourmet", "soloHealing"], missionPrompts: ["알록달록 삼색 떡만두국 그릇이 가장 예쁘게 보이도록 정갈한 먹방 샷 찍기", "창밖 부암동 풍경과 손만두 접시가 함께 담기게 한 컷 남기기"]),
            RoutePlace(id: "buam-gyeyeolsa", regionSlug: "seochon-buamdong", cluster: "buam-hill", parkingWalkMin: 3, parkingNote: "부암동 주민센터 인근 공영주차장 도보 3분", walkDifficulty: "hill", operatingHours: "12:00-23:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "계열사", category: .restaurant, mealSlot: "dinner", lat: 37.5918, lng: 126.9647, stayMinutes: 65, signature: "바삭한 옛날 후라이드 치킨과 굵은 통감자튀김", description: "부암동 여행의 저녁을 유쾌하게 마무리하는 서울 3대 치킨 노포", tags: ["friendsTrip", "friendsGathering", "groupSocial", "workshopMT", "coupleDate"], missionPrompts: ["노릇한 후라이드 치킨과 굵은 통감자튀김 앞에서 하루 완주 건배 인증샷 찍기", "첫 닭다리 집어 올리는 순간을 바삭하게 포착해 기록하기"])
        ],
        "seongsu-seoulforest": [
            RoutePlace(id: "seongsu-seoul-forest", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 0, parkingNote: "서울숲 공영주차장 바로 연결", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "서울숲 거울연못·사슴방사장", category: .attraction, mealSlot: nil, lat: 37.5444, lng: 127.0376, stayMinutes: 60, signature: "울창한 메타세쿼이아 길과 도심 속 거울연못 산책", description: "사계절 산책과 스냅 촬영이 모두 만족스러운 성수동 대표 녹지 공원", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "familyTrip", "parentsCare", "workshopMT"], missionPrompts: ["거울연못 수면에 숲과 하늘이 데칼코마니처럼 비치는 반영 사진 촬영하기", "메타세쿼이아 가로수길 한가운데서 숲 터널 원근감 살린 스냅 찍기", "서울숲 잔디밭 피크닉 무드로 초록 배경 가득한 인증샷 남기기"]),
            RoutePlace(id: "seongsu-understands", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 2, parkingNote: "서울숲역 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "10:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "언더스탠드에비뉴", category: .attraction, mealSlot: nil, lat: 37.5436, lng: 127.0402, stayMinutes: 45, signature: "컨테이너 편집샵·독립 브랜드 쇼룸과 야외 광장", description: "서울숲 입구 바로 옆에서 트렌디한 라이프스타일 굿즈를 둘러보는 복합 공간", tags: ["friendsTrip", "coupleDate", "friendsGathering", "soloPhotoWalk", "groupSocial"], missionPrompts: ["알록달록 컨테이너 외관 앞에서 컬러 매치 스트리트 스냅 찍기", "야외 광장 쇼룸 거리에서 마음에 든 디자인 오브제와 함께 인증샷 남기기"]),
            RoutePlace(id: "seongsu-d-museum", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 0, parkingNote: "아크로서울포레스트 지하주차장 자체 연결", walkDifficulty: "easy", operatingHours: "11:00-18:00", closedDays: ["월"], breakTime: nil, isLargeVenue: true, name: "디뮤지엄 서울숲", category: .attraction, mealSlot: nil, lat: 37.5442, lng: 127.0446, stayMinutes: 65, signature: "대형 라이프스타일·현대미술 기획전과 감각적 아트샵", description: "서울숲 바로 옆에서 날씨 걱정 없이 세련된 전시를 즐기는 복합 아트 공간", tags: ["coupleDate", "soloPhotoWalk", "friendsTrip", "parentsCare", "familyTrip"], missionPrompts: ["디뮤지엄 로비 전시 타이포그래피 앞에서 오늘의 전시 관람 인증샷 찍기", "아트샵 감성 엽서나 전시 티켓을 손에 들고 감각적인 클로즈업 샷 남기기"]),
            RoutePlace(id: "seongsu-yeonmujang-popup", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, parkingNote: "성수동2가 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-20:30", closedDays: [], breakTime: nil, isLargeVenue: false, name: "연무장길 팝업 스트리트", category: .attraction, mealSlot: nil, lat: 37.5438, lng: 127.0544, stayMinutes: 65, signature: "붉은 벽돌 공장 개조 플래그십 스토어와 시즌 팝업", description: "성수동만의 크리에이티브 감성이 집약된 핵심 도보 탐험 구간", tags: ["friendsTrip", "coupleDate", "soloPhotoWalk", "friendsGathering", "groupSocial"], missionPrompts: ["붉은 벽돌 팝업 스토어 외관 앞에서 성수 힙스터 포즈 인증샷 찍기", "연무장길에서 가장 개성 있는 브랜드 파사드·포토존 한 컷 남기기"]),
            RoutePlace(id: "seongsu-lcdc", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, parkingNote: "인근 성수동 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-20:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "LCDC SEOUL", category: .attraction, mealSlot: nil, lat: 37.5425, lng: 127.0558, stayMinutes: 50, signature: "중정 마당과 취향 편집샵·문구·향수 브랜드가 모인 복합 공간", description: "옛 자동차 수리공장을 감각적으로 재해석한 성수동 취향 탐험 아지트", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "soloHealing", "friendsGathering"], missionPrompts: ["LCDC 중정 마당과 2층 계단이 함께 보이는 건축 감성 컷 찍기", "편집샵에서 발견한 오늘의 취향 저격 소품 앞 인증샷 남기기"]),
            RoutePlace(id: "seongsu-camel-coffee", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 3, parkingNote: "서울숲 공영주차장 도보 3분", walkDifficulty: "easy", operatingHours: "10:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "센터커피 서울숲점", category: .cafe, mealSlot: nil, lat: 37.5458, lng: 127.0419, stayMinutes: 50, signature: "서울숲 뷰 통창과 스페셜티 게이샤 핸드드립", description: "공원 숲을 바라보며 여유롭게 휴식하기 좋은 성수 대표 로스터리", tags: ["soloHealing", "coupleDate", "parentsCare", "soloGourmet", "friendsTrip"], missionPrompts: ["서울숲 초록 나무가 보이는 통창을 배경으로 핸드드립 커피잔 실루엣 찍기", "로스터리 원두 노트 카드와 커피 한 잔을 감성적으로 배치해 촬영하기"]),
            RoutePlace(id: "seongsu-onion-cafe", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, parkingNote: "성수역 인근 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "08:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "카페 어니언 성수", category: .cafe, mealSlot: nil, lat: 37.5448, lng: 127.0582, stayMinutes: 50, signature: "인더스트리얼 베이커리 공간과 눈꽃 슈가파우더 팡도르", description: "옛 금속공장을 살린 루프탑과 시그니처 베이커리로 유명한 성수 랜드마크", tags: ["friendsTrip", "coupleDate", "familyTrip", "groupSocial", "workshopMT"], missionPrompts: ["눈꽃 슈가파우더가 소복한 팡도르와 콘크리트 벽면이 어우러진 인증샷 찍기", "성수 어니언 루프탑 테라스에서 커피와 빵을 두고 하늘 배경 한 컷 남기기"]),
            RoutePlace(id: "seongsu-lowkey-coffee", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, parkingNote: "연무장길 인근 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "10:00-20:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "로우키 성수", category: .cafe, mealSlot: nil, lat: 37.5432, lng: 127.0531, stayMinutes: 45, signature: "성수 로컬 스페셜티 에스프레소 바와 아늑한 우드 톤 공간", description: "커피 애호가들이 꼭 들르는 성수동 대표 스페셜티 로스터리 카페", tags: ["soloGourmet", "soloHealing", "coupleDate", "friendsTrip"], missionPrompts: ["따뜻한 우드 카운터 위 라떼 아트 또는 필터 커피 클로즈업 샷 찍기", "로우키 시그니처 컵 슬리브를 들고 성수 골목 감성 컷 남기기"]),
            RoutePlace(id: "seongsu-halmae-recipe", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 2, parkingNote: "서울숲길 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:00", closedDays: ["화"], breakTime: "15:00-17:00", isLargeVenue: false, name: "할머니의 레시피", category: .restaurant, mealSlot: "lunch", lat: 37.5455, lng: 127.0412, stayMinutes: 55, signature: "숨뼈국·쌈밥 정식과 정갈한 가정식 반찬", description: "서울숲 골목에서 따뜻한 한식 한 상으로 점심을 즐기기 좋은 식당", tags: ["parentsCare", "familyTrip", "soloGourmet", "coupleDate", "soloHealing"], missionPrompts: ["정갈한 한식 정식 한 상을 위에서 내려다본 항공 샷으로 기록하기", "가장 먹음직스러운 반찬 한 점과 따뜻한 국물 그릇 클로즈업 찍기"]),
            RoutePlace(id: "seongsu-nanpo", regionSlug: "seongsu-seoulforest", cluster: "seoulforest-atelier", parkingWalkMin: 2, parkingNote: "서울숲 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:30", closedDays: [], breakTime: "15:30-17:00", isLargeVenue: false, name: "난포 성수", category: .restaurant, mealSlot: "both", lat: 37.5452, lng: 127.0427, stayMinutes: 55, signature: "제철 회 묵은지말이와 전복 들깨 국수 한식 다이닝", description: "서울숲 아틀리에길에서 감각적인 제철 한식을 맛보는 인기 식당", tags: ["coupleDate", "friendsTrip", "familyTrip", "soloGourmet", "friendsGathering"], missionPrompts: ["정갈하게 말린 제철 회 묵은지말이 플레이트 인증샷 남기기", "모던한 한식 테이블 세팅과 음식이 어우러진 감성 다이닝 컷 찍기"]),
            RoutePlace(id: "seongsu-somunnan-gamjatang", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 0, parkingNote: "식당 전용 주차장 보유", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "소문난 성수 감자탕", category: .restaurant, mealSlot: "both", lat: 37.5428, lng: 127.0546, stayMinutes: 60, signature: "깊고 칼칼한 등뼈 육수와 볶음밥 마무리", description: "성수동 토박이부터 여행객까지 줄 서서 먹는 대표 로컬 맛집", tags: ["friendsTrip", "friendsGathering", "groupSocial", "workshopMT", "soloGourmet"], missionPrompts: ["들깨가루 듬뿍 올라간 감자탕 냄비와 건배 포즈 인증샷 찍기", "마무리 볶음밥을 하트 또는 스마일 모양으로 꾸며 한 컷 남기기"]),
            RoutePlace(id: "seongsu-ddarokukbap-bistro", regionSlug: "seongsu-seoulforest", cluster: "seongsu-yeonmujang", parkingWalkMin: 2, parkingNote: "성수역 인근 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:00", closedDays: [], breakTime: "15:00-16:30", isLargeVenue: false, name: "성수 다락", category: .restaurant, mealSlot: "dinner", lat: 37.5451, lng: 127.0556, stayMinutes: 65, signature: "폭신한 다락 오므라이스와 매콤 크림 파스타", description: "아늑한 조명 아래 데이트·소모임 저녁 식사로 인기 있는 성수 양식 비스트로", tags: ["coupleDate", "friendsTrip", "friendsGathering", "familyTrip"], missionPrompts: ["폭신한 오므라이스 반으로 가른 직후의 황금빛 비주얼 포착하기", "아늑한 저녁 조명 아래 파스타·오므라이스 플레이트 투샷 남기기"])
        ],
        "yeonnam-mangwon": [
            RoutePlace(id: "yeonnam-forest-park", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, parkingNote: "연남동 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "경의선숲길 연트럴파크", category: .attraction, mealSlot: nil, lat: 37.5612, lng: 126.9245, stayMinutes: 50, signature: "도심 철길 공원 산책로와 독립 서점·소품샵 거리", description: "연남동의 여유로운 로컬 분위기를 가장 잘 느끼는 산책 코스", tags: ["soloHealing", "coupleDate", "friendsTrip", "soloPhotoWalk", "familyTrip"], missionPrompts: ["경의선숲길 철길 산책로 가로수 아래서 발걸음 스냅 인증샷 찍기", "숲길 옆 아기자기한 가게 간판과 초록 잔디가 함께 보이게 한 컷 남기기"]),
            RoutePlace(id: "yeonnam-dongjin-market", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 3, parkingNote: "연남동 주민센터 인근 공영주차장 도보 3분", walkDifficulty: "easy", operatingHours: "11:00-20:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "동진시장 공방 골목", category: .attraction, mealSlot: nil, lat: 37.5625, lng: 126.9258, stayMinutes: 45, signature: "핸드메이드 소품샵과 로컬 작가 아틀리에", description: "경의선숲길에서 도보 3분 거리에 펼쳐진 개성 만점 공방·편집샵 구역", tags: ["friendsTrip", "coupleDate", "soloPhotoWalk", "friendsGathering"], missionPrompts: ["공방 골목 소품샵에서 발견한 가장 귀여운 엽서나 키링 인증샷 찍기", "동진시장 레트로 간판 앞에서 뉴트로 감성 포즈 한 컷 남기기"]),
            RoutePlace(id: "yeonnam-books-alley", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, parkingNote: "연남동 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "12:00-21:00", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "연남동 독립서점·소품 골목", category: .attraction, mealSlot: nil, lat: 37.5621, lng: 126.9249, stayMinutes: 45, signature: "개성 있는 큐레이션 독립 서점과 아날로그 문구점 골목", description: "조용한 연남 골목 안쪽에서 취향의 책과 문구를 발견하는 산책 구간", tags: ["soloHealing", "soloPhotoWalk", "coupleDate", "friendsTrip"], missionPrompts: ["독립서점 쇼윈도 앞에서 오늘의 기분과 닮은 책 제목 찾아 인증샷 찍기", "연남동 주택 개조 골목의 아기자기한 입구 계단에서 감성 스냅 남기기"]),
            RoutePlace(id: "mangwon-traditional-market", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 0, parkingNote: "망원시장 공영주차장 바로 인접", walkDifficulty: "easy", operatingHours: "09:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "망원시장 & 망리단길", category: .attraction, mealSlot: nil, lat: 37.5565, lng: 126.9061, stayMinutes: 60, signature: "닭강정·고로케 시장 투어와 아기자기한 소품샵", description: "활기찬 재래시장 간식 미션과 감각적인 망리단길 산책을 한 번에 즐기는 코스", tags: ["soloGourmet", "friendsTrip", "familyTrip", "groupSocial", "parentsCare", "workshopMT"], missionPrompts: ["망원시장에서 산 닭강정·고로케 등 시장 간식 2종 이상 들고 인증샷 찍기", "망원시장 활기찬 골목 간판과 함께 먹거리 쇼핑 완주 스냅 남기기"]),
            RoutePlace(id: "mangwon-seoul-battleship-park", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 0, parkingNote: "망원한강공원 제2주차장 바로 앞", walkDifficulty: "easy", operatingHours: "09:00-20:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "망원한강공원 & 서울함공원", category: .attraction, mealSlot: nil, lat: 37.5558, lng: 126.8986, stayMinutes: 50, signature: "탁 트인 한강 수변 잔디밭과 성산대교 노을 명소", description: "한강 바람을 맞으며 성산대교와 윤슬을 감상하는 망원 최고의 개방감 스팟", tags: ["soloHealing", "coupleDate", "familyTrip", "parentsCare", "soloPhotoWalk", "workshopMT"], missionPrompts: ["한강 수면 윤슬과 성산대교가 함께 들어오도록 와이드 풍경 샷 찍기", "망원한강공원 강변 난간 앞에서 바람 맞는 자유로운 실루엣 인증샷 남기기"]),
            RoutePlace(id: "yeonnam-layered-cafe", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, parkingNote: "연남동 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "카페 레이어드 연남", category: .cafe, mealSlot: nil, lat: 37.5628, lng: 126.9242, stayMinutes: 50, signature: "유럽 빈티지 주택 인테리어와 스콘·당근케이크", description: "사진 찍기 좋은 감성 공간에서 디저트와 커피를 즐기는 연남 대표 카페", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "friendsGathering"], missionPrompts: ["빈티지 접시 위 스콘·케이크와 커피를 유럽 감성 테이블 샷으로 촬영하기", "카페 레이어드 주택 외관의 하얀 창문 앞에서 디저트 투어 인증샷 남기기"]),
            RoutePlace(id: "yeonnam-taylor-coffee", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, parkingNote: "연남동 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "테일러커피 연남", category: .cafe, mealSlot: nil, lat: 37.5615, lng: 126.9254, stayMinutes: 45, signature: "부드러운 크림 모카와 블루지 라떼", description: "연남동 커피 신을 대표하는 깊은 풍미의 시그니처 크림 커피 로스터리", tags: ["soloGourmet", "soloHealing", "coupleDate", "friendsTrip"], missionPrompts: ["크림 모카 위 코코아 파우더가 온전할 때 완벽한 클로즈업 샷 찍기", "아늑한 우드 테이블에서 두 잔의 커피를 나란히 두고 감성 컷 남기기"]),
            RoutePlace(id: "mangwon-hangang-cafe", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 0, parkingNote: "망원한강공원 주차장 도보 1분 이내", walkDifficulty: "easy", operatingHours: "10:30-22:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "망원한강공원 리버뷰 카페", category: .cafe, mealSlot: nil, lat: 37.5554, lng: 126.8998, stayMinutes: 55, signature: "노을 지는 한강 파노라마 뷰와 시그니처 라떼", description: "한강 바람을 맞으며 여유롭게 쉬어가기 좋은 망원 강변 휴식처", tags: ["soloHealing", "coupleDate", "parentsCare", "familyTrip", "groupSocial"], missionPrompts: ["한강 리버뷰 창가에서 강물과 커피 잔 실루엣을 한 프레임에 담아 찍기", "노을빛 또는 한강 하늘이 비치는 창가 자리에서 휴식 인증샷 남기기"]),
            RoutePlace(id: "yeonnam-sopoong-noodle", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, parkingNote: "연남동 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:00", closedDays: ["화"], breakTime: "15:00-17:00", isLargeVenue: false, name: "하하 연남 본점", category: .restaurant, mealSlot: "lunch", lat: 37.5618, lng: 126.9261, stayMinutes: 55, signature: "바삭한 가지볶음과 수제 군만두·짜장면", description: "연남동 화교 거리 감성을 느낄 수 있는 오랜 중식 로컬 맛집", tags: ["soloGourmet", "friendsTrip", "familyTrip", "parentsCare", "groupSocial"], missionPrompts: ["윤기 흐르는 가지볶음과 바삭한 군만두 한 상을 맛있게 항공 샷으로 찍기", "연남동 화교 노포 감성 가득한 테이블에서 첫 젓가락 인증샷 남기기"]),
            RoutePlace(id: "yeonnam-soyi-yeonnam", regionSlug: "yeonnam-mangwon", cluster: "yeonnam-park", parkingWalkMin: 2, parkingNote: "연남동 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:30", closedDays: [], breakTime: "15:00-17:00", isLargeVenue: false, name: "소이연남", category: .restaurant, mealSlot: "both", lat: 37.561, lng: 126.9236, stayMinutes: 50, signature: "진한 소고기 태국 쌀국수와 바삭한 소이뽀삐아", description: "경의선숲길 초입에서 이국적인 방콕 현지 미식을 즐기는 연남 인기 식당", tags: ["soloGourmet", "friendsTrip", "coupleDate", "friendsGathering"], missionPrompts: ["진한 국물의 소고기 쌀국수와 고수·라임 토핑을 담아 이국적 먹방 샷 찍기", "경의선숲길 앞 레트로 간판과 함께 연남 미식 탐방 인증샷 남기기"]),
            RoutePlace(id: "mangwon-soondae-guk", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 1, parkingNote: "망원역 인근 공영주차장 도보 1분", walkDifficulty: "easy", operatingHours: "11:00-23:00", closedDays: ["일"], breakTime: nil, isLargeVenue: false, name: "망원 즉석우동 돈까스", category: .restaurant, mealSlot: "both", lat: 37.5562, lng: 126.9082, stayMinutes: 50, signature: "얼큰한 즉석 수타 우동과 바삭한 왕돈까스", description: "망원동 현지인들이 애정하는 든든한 가성비 노포", tags: ["soloGourmet", "friendsTrip", "familyTrip", "friendsGathering"], missionPrompts: ["얼큰한 즉석 수타 우동과 접시 가득 왕돈까스 꿀조합 인증샷 찍기", "노포 감성 우동 그릇 앞에서 숟가락 들기 전 리얼 먹방 컷 남기기"]),
            RoutePlace(id: "mangwon-bistro-dinner", regionSlug: "yeonnam-mangwon", cluster: "mangwon-hub", parkingWalkMin: 2, parkingNote: "망원시장 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:30", closedDays: ["월", "화"], breakTime: "15:00-17:30", isLargeVenue: false, name: "주오일식당 망원", category: .restaurant, mealSlot: "dinner", lat: 37.5569, lng: 126.9052, stayMinutes: 65, signature: "시그니처 치킨 커리와 로제 파스타 플레이트", description: "망리단길 저녁 무드를 완성하는 감성 다이닝 키친", tags: ["coupleDate", "friendsTrip", "friendsGathering", "workshopMT"], missionPrompts: ["따뜻한 저녁 조명 아래 치킨 커리와 파스타 플레이트 인증샷 찍기", "망리단길 아늑한 창가 테이블에서 하루 마무리 건배 컷 남기기"])
        ],
        "jamsil-songridangil": [
            RoutePlace(id: "jamsil-seokchon-lake", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 0, parkingNote: "석촌호수 동호 공영주차장 바로 연결", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "석촌호수 동호 산책로", category: .attraction, mealSlot: nil, lat: 37.5103, lng: 127.1059, stayMinutes: 55, signature: "호수 수변 데크와 도심 스카이라인 포토존", description: "계절마다 아름다운 풍경과 야경을 함께 즐길 수 있는 잠실 대표 산책 명소", tags: ["soloHealing", "coupleDate", "familyTrip", "parentsCare", "soloPhotoWalk"], missionPrompts: ["석촌호수 수변 데크에서 호수와 초고층 타워가 한 프레임에 담기게 촬영하기", "호수 산책로 가로수 아래서 물빛이 반짝이는 감성 스냅 남기기"]),
            RoutePlace(id: "songridangil-atelier-street", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, parkingNote: "송파동 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "송리단길 소품샵·부티크 골목", category: .attraction, mealSlot: nil, lat: 37.5093, lng: 127.1086, stayMinutes: 45, signature: "감각적인 디저트·편집샵과 유럽풍 골목 쇼윈도", description: "석촌호수 바로 건너편에서 소품 구경과 스냅 촬영을 즐기는 감성 골목", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "friendsGathering"], missionPrompts: ["송리단길 감성 쇼윈도나 예쁜 테라스 외관 앞에서 스트리트 인증샷 찍기", "소품샵에서 고른 귀여운 아이템 또는 골목 간판과 함께 한 컷 남기기"]),
            RoutePlace(id: "jamsil-museum-of-art", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, parkingNote: "롯데월드타워 대형 지하주차장 자체 연결", walkDifficulty: "easy", operatingHours: "10:30-19:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "롯데뮤지엄 & 서울스카이", category: .attraction, mealSlot: nil, lat: 37.5131, lng: 127.1025, stayMinutes: 70, signature: "현대미술 대형 전시와 123층 서울 파노라마 전망", description: "날씨에 구애받지 않고 전시와 전망을 함께 즐기는 잠실 랜드마크", tags: ["coupleDate", "familyTrip", "parentsCare", "groupSocial", "workshopMT"], missionPrompts: ["서울 스카이라인 또는 뮤지엄 로비에서 잠실 랜드마크 방문 인증샷 찍기", "타워 아래 잔디 광장에서 하늘 끝까지 뻗은 건축물 로우앵글 샷 남기기"]),
            RoutePlace(id: "jamsil-seokchon-west-lake", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, parkingNote: "석촌호수 서호 주차장 및 롯데몰 주차장 인접", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "석촌호수 서호 & 매직아일랜드 뷰포인트", category: .attraction, mealSlot: nil, lat: 37.5119, lng: 127.1004, stayMinutes: 50, signature: "호수 너머 동화 같은 매직캐슬과 수변 반영 스팟", description: "잠실의 낭만적인 캐슬 뷰와 호수 산책을 한 번에 담는 포토 명소", tags: ["coupleDate", "soloPhotoWalk", "familyTrip", "friendsTrip", "soloHealing"], missionPrompts: ["호수 너머 매직캐슬이 배경에 선명하게 보이도록 동화 감성 인증샷 찍기", "서호 산책로에서 손 하트 또는 브이 포즈로 호수 뷰 스냅 남기기"]),
            RoutePlace(id: "jamsil-olympic-park", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 0, parkingNote: "올림픽공원 남2문 주차장 자체 연결", walkDifficulty: "moderate", operatingHours: "05:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "소마미술관 & 몽촌토성", category: .attraction, mealSlot: nil, lat: 37.5159, lng: 127.1156, stayMinutes: 65, signature: "나홀로나무 초원과 야외 조각 공원 산책", description: "탁 트인 잔디 언덕과 미술 전시를 여유롭게 즐기는 힐링 스팟", tags: ["soloHealing", "soloPhotoWalk", "familyTrip", "parentsCare", "workshopMT"], missionPrompts: ["초원 언덕길에서 하늘이 절반 이상 보이도록 탁 트인 와이드 샷 찍기", "야외 조각 작품 앞에서 조각상 포즈를 따라 하며 유쾌한 인증샷 남기기"]),
            RoutePlace(id: "songridangil-knotted", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, parkingNote: "송리단길 인근 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "카페 페퍼 송리단길", category: .cafe, mealSlot: nil, lat: 37.5091, lng: 127.1082, stayMinutes: 50, signature: "글루텐프리 수제 파이와 아늑한 우드 인테리어", description: "석촌호수 바로 앞 송리단길에서 달콤한 디저트를 즐기는 인기 카페", tags: ["coupleDate", "friendsTrip", "soloHealing", "friendsGathering"], missionPrompts: ["수제 파이 단면과 따뜻한 음료가 함께 보이게 달콤한 티타임 샷 찍기", "아늑한 우드 톤 창가 자리에서 송리단길 디저트 인증샷 남기기"]),
            RoutePlace(id: "songridangil-gabae-do", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, parkingNote: "석촌호수 동호 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "가배도 송파", category: .cafe, mealSlot: nil, lat: 37.5089, lng: 127.1077, stayMinutes: 50, signature: "차분한 일본식 우드 다실 분위기와 말차 티라미수·판나코타", description: "석촌호수 근처에서 조용하게 대화 나누기 좋은 감성 티·커피 하우스", tags: ["soloHealing", "coupleDate", "parentsCare", "soloPhotoWalk"], missionPrompts: ["부드러운 티라미수·판나코타 디저트와 커피잔을 차분한 조명 아래 담아 찍기", "고즈넉한 다실 무드의 우드 창살을 배경으로 감성 한 컷 남기기"]),
            RoutePlace(id: "jamsil-lounge-cafe", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, parkingNote: "롯데월드몰 지하주차장 자체 연결", walkDifficulty: "easy", operatingHours: "10:30-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "블루보틀 잠실 카페", category: .cafe, mealSlot: nil, lat: 37.5135, lng: 127.1038, stayMinutes: 45, signature: "싱글 오리진 푸어오버와 뉴올리언스 라떼", description: "깔끔한 미니멀 공간에서 향긋한 커피로 숨 고르기 좋은 로스터리", tags: ["soloGourmet", "coupleDate", "parentsCare", "friendsTrip"], missionPrompts: ["미니멀한 바에서 시그니처 블루 로고 컵을 들고 깔끔한 인증샷 찍기", "푸어오버 커피와 와플 디저트를 깔끔한 화이트 톤으로 기록하기"]),
            RoutePlace(id: "songridangil-godit", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, parkingNote: "송파동 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:30", closedDays: [], breakTime: nil, isLargeVenue: false, name: "갓잇 송리단길", category: .restaurant, mealSlot: "lunch", lat: 37.5095, lng: 127.1074, stayMinutes: 55, signature: "직화 파히타 플래터와 쉬림프 타코", description: "송리단길에서 활기차고 든든한 점심 한 끼로 사랑받는 멕시칸 다이닝", tags: ["friendsTrip", "coupleDate", "friendsGathering", "familyTrip"], missionPrompts: ["알록달록 직화 파히타 플래터와 직접 싼 타코 한 쌈 인증샷 찍기", "이국적인 멕시칸 테이블 세팅 위에서 활기찬 점심 건배 샷 남기기"]),
            RoutePlace(id: "songridangil-manpuku", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, parkingNote: "송리단길 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:00", closedDays: ["월"], breakTime: "15:00-17:00", isLargeVenue: false, name: "만푸쿠 잠실", category: .restaurant, mealSlot: "both", lat: 37.5086, lng: 127.1091, stayMinutes: 55, signature: "두툼한 연어 뱃살 덮밥과 정갈한 일식 정식", description: "친절한 서비스와 신선한 재료로 유명한 송리단길 대표 덮밥 전문점", tags: ["soloGourmet", "coupleDate", "parentsCare", "familyTrip"], missionPrompts: ["두툼한 연어가 반짝이는 덮밥 한 그릇을 먹기 전 베스트 각도로 찍기", "정갈한 일식 쟁반 세팅 전체가 담기도록 깔끔한 미식 인증샷 남기기"]),
            RoutePlace(id: "songridangil-downtowner", regionSlug: "jamsil-songridangil", cluster: "songridangil-lake", parkingWalkMin: 2, parkingNote: "석촌호수 동호 주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "다운타우너 잠실", category: .restaurant, mealSlot: "both", lat: 37.5097, lng: 127.1066, stayMinutes: 45, signature: "신선한 아보카도 버거와 갈릭 버터 프라이즈", description: "석촌호수 산책 전후 가볍고 힙하게 즐기는 프리미엄 수제버거 맛집", tags: ["friendsTrip", "coupleDate", "soloGourmet", "friendsGathering"], missionPrompts: ["초록 아보카도가 듬뿍 들어간 수제버거 단면이 보이게 인증샷 찍기", "버거 박스와 감자튀김을 나란히 세팅해 송리단길 런치 컷 남기기"]),
            RoutePlace(id: "jamsil-hanwoo-bistro", regionSlug: "jamsil-songridangil", cluster: "jamsil-lotte", parkingWalkMin: 0, parkingNote: "롯데월드타워·몰 주차장 자체 이용", walkDifficulty: "easy", operatingHours: "11:30-22:00", closedDays: [], breakTime: "15:00-17:30", isLargeVenue: false, name: "석촌호수 다이닝 123", category: .restaurant, mealSlot: "dinner", lat: 37.5125, lng: 127.103, stayMinutes: 70, signature: "석촌호수 야경 뷰 스테이크와 트러플 리조또", description: "잠실의 반짝이는 야경과 함께 하루를 마무리하는 프라이빗 저녁 식사", tags: ["coupleDate", "parentsCare", "familyTrip", "groupSocial", "workshopMT"], missionPrompts: ["석촌호수 야경이 반짝이는 창가에서 저녁 식사 완주 건배 샷 찍기", "스테이크·리조또 메인 디시가 돋보이도록 근사한 다이닝 한 컷 남기기"])
        ],
        "ikseon-euljiro": [
            RoutePlace(id: "ikseon-hanok-alley", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, parkingNote: "종묘 공영주차장 또는 낙원상가 주차장 도보 2분", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "익선동 한옥거리", category: .attraction, mealSlot: nil, lat: 37.5743, lng: 126.9898, stayMinutes: 50, signature: "100년 한옥 골목과 레트로 공방·부티크 샵", description: "전통 한옥과 현대적 감성이 맞닿은 서울 대표 뉴트로 산책 골목", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "soloHealing", "familyTrip"], missionPrompts: ["100년 한옥 기와 처마 아래서 뉴트로 감성 인물 사진 한 장 남기기", "좁고 정겨운 익선동 골목 교차로에서 레트로 간판과 함께 스냅 찍기"]),
            RoutePlace(id: "ikseon-jongmyo-walk", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 1, parkingNote: "종묘 공영주차장 도보 1분", walkDifficulty: "easy", operatingHours: "00:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "종묘 돌담길 & 순라길", category: .attraction, mealSlot: nil, lat: 37.5746, lng: 126.9922, stayMinutes: 45, signature: "유네스코 세계유산 종묘 외곽의 고즈넉한 돌담 산책", description: "익선동 바로 옆에서 차분하게 걷기 좋은 서순라길 주얼리 공방 거리", tags: ["soloHealing", "parentsCare", "coupleDate", "soloPhotoWalk"], missionPrompts: ["종묘 돌담을 배경으로 나란히 걷는 그림자 또는 뒷모습 인증샷 찍기", "서순라길 돌담과 한옥 공방이 어우러진 고즈넉한 거리 컷 남기기"]),
            RoutePlace(id: "ikseon-nakwon-arcade", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 1, parkingNote: "낙원상가 공영주차장 도보 1분", walkDifficulty: "easy", operatingHours: "10:00-20:00", closedDays: ["일"], breakTime: nil, isLargeVenue: true, name: "낙원악기상가 & 멋쟁이 옥상정원", category: .attraction, mealSlot: nil, lat: 37.5729, lng: 126.9879, stayMinutes: 45, signature: "세계 최대 규모 빈티지 악기상가와 종로 도심 옥상뷰", description: "익선동 바로 옆에서 아날로그 악기 구경과 레트로 건축을 체험하는 명소", tags: ["soloPhotoWalk", "friendsTrip", "coupleDate", "groupSocial", "friendsGathering"], missionPrompts: ["낙원악기상가 복도에서 빈티지 기타·키보드 진열창 배경으로 뉴트로 샷 찍기", "옥상정원 전망대에서 종로 기와와 도심 스카이라인 인증샷 남기기"]),
            RoutePlace(id: "euljiro-sewoon-plaza", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 0, parkingNote: "세운상가 공영주차장 자체 연결", walkDifficulty: "easy", operatingHours: "09:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: true, name: "세운상가 & 다시세운 옥상전망대", category: .attraction, mealSlot: nil, lat: 37.5688, lng: 126.9951, stayMinutes: 50, signature: "남산과 종묘가 한눈에 들어오는 도심 옥상 전망대", description: "레트로 전자상가와 힙지로 감성 카페·전시가 공존하는 도심 탐험 스팟", tags: ["soloPhotoWalk", "friendsTrip", "groupSocial", "workshopMT", "friendsGathering"], missionPrompts: ["다시세운 옥상전망대에서 남산타워와 도심 지붕을 배경으로 파노라마 샷 찍기", "공중보행데크 난간에서 레트로 서울 감성 가득한 인증샷 남기기"]),
            RoutePlace(id: "euljiro-print-alley", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 2, parkingNote: "을지로3가 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "10:00-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "을지로 인쇄골목 & 힙지로 아지트", category: .attraction, mealSlot: nil, lat: 37.5669, lng: 126.9932, stayMinutes: 45, signature: "오래된 인쇄소 간판 사이 숨어 있는 전시 공간과 빈티지 샵", description: "낮에는 인쇄소, 밤에는 힙한 문화 공간으로 변신하는 을지로의 매력 골목", tags: ["soloPhotoWalk", "friendsTrip", "coupleDate", "friendsGathering"], missionPrompts: ["을지로 특유의 레트로 한글 간판과 좁은 계단 입구에서 필름 감성 스냅 찍기", "골목 속 숨은 갤러리·편집샵 포스터 앞에서 힙지로 탐험 인증샷 남기기"]),
            RoutePlace(id: "ikseon-cheongsudang", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, parkingNote: "종묘 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "10:30-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "청수당 익선", category: .cafe, mealSlot: nil, lat: 37.574, lng: 126.9896, stayMinutes: 50, signature: "대나무 연못 정원과 스톤 드립 커피·수플레 카스텔라", description: "물 위 징검다리를 건너 입장하는 익선동 대표 정원 카페", tags: ["coupleDate", "friendsTrip", "soloPhotoWalk", "parentsCare", "soloHealing"], missionPrompts: ["대나무 연못 징검다리 입구와 등불이 어우러진 몽환적인 인증샷 찍기", "돌 테이블 위 스톤 드립 커피와 수플레 카스텔라 감성 컷 남기기"]),
            RoutePlace(id: "ikseon-mil-toast", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, parkingNote: "종묘 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "08:00-22:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "밀토스트 익선", category: .cafe, mealSlot: nil, lat: 37.5742, lng: 126.9904, stayMinutes: 45, signature: "대나무 찜기에 갓 쪄낸 폭신한 스팀 식빵과 수플레 토스트", description: "한옥 창가에서 고소한 빵 냄새와 함께 여유를 즐기는 익선동 브런치 카페", tags: ["coupleDate", "friendsTrip", "familyTrip", "soloHealing"], missionPrompts: ["대나무 찜기 속 갓 나온 스팀 식빵을 결대로 찢기 직전 클로즈업 샷 찍기", "따뜻한 한옥 테이블 위 식빵과 버터·음료 브런치 항공 샷 남기기"]),
            RoutePlace(id: "euljiro-horangii-coffee", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 1, parkingNote: "대림상가 공영주차장 도보 1분", walkDifficulty: "easy", operatingHours: "11:00-19:30", closedDays: ["월"], breakTime: nil, isLargeVenue: false, name: "호랑이 커피 대림상가", category: .cafe, mealSlot: nil, lat: 37.5675, lng: 126.9952, stayMinutes: 40, signature: "달콤하고 묵직한 호랑이 라떼와 후르츠 산도", description: "을지로 대림상가 보행데크에서 힙지로 감성을 만끽하는 로컬 커피바", tags: ["soloGourmet", "friendsTrip", "coupleDate", "friendsGathering"], missionPrompts: ["호랑이 로고 컵에 담긴 라떼와 후르츠 산도를 보행데크 배경으로 찍기", "레트로한 대림상가 복도 감성과 커피 한 잔을 함께 담아 인증샷 남기기"]),
            RoutePlace(id: "ikseon-changsudang-kitchen", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, parkingNote: "종묘 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:30", closedDays: [], breakTime: "15:00-17:00", isLargeVenue: false, name: "익선동 온천집", category: .restaurant, mealSlot: "lunch", lat: 37.5738, lng: 126.9901, stayMinutes: 55, signature: "편백나무 찜과 1인 샤브샤브 정식", description: "한옥 마당의 온천 콘셉트 공간에서 따뜻하게 즐기는 점심 식사", tags: ["coupleDate", "parentsCare", "familyTrip", "soloGourmet"], missionPrompts: ["편백나무 찜 뚜껑을 연 직후 김이 피어오르는 순간을 포착해 찍기", "한옥 온천 정원 뷰가 살짝 보이는 정갈한 점심 상차림 인증샷 남기기"]),
            RoutePlace(id: "ikseon-changhwadang", regionSlug: "ikseon-euljiro", cluster: "ikseon-hanok", parkingWalkMin: 2, parkingNote: "종묘 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:30-21:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "창화당 익선", category: .restaurant, mealSlot: "both", lat: 37.5741, lng: 126.9893, stayMinutes: 50, signature: "바삭한 모듬 지짐만두와 새콤달콤 쫄면·떡볶이", description: "한옥 마당에서 정겨운 분식·만두 요리를 감각적으로 즐기는 익선동 인기 맛집", tags: ["friendsTrip", "coupleDate", "soloGourmet", "familyTrip", "friendsGathering"], missionPrompts: ["노릇노릇 구워진 모듬 지짐만두 한 접시와 쫄면 꿀조합 샷 찍기", "레트로 한옥 창문가에서 익선동 미식 인증샷 남기기"]),
            RoutePlace(id: "euljiro-eulji-myeonok", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 2, parkingNote: "을지로3가 민영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "11:00-21:00", closedDays: ["일"], breakTime: nil, isLargeVenue: false, name: "을지로 보석·노포 국수집", category: .restaurant, mealSlot: "both", lat: 37.5672, lng: 126.9938, stayMinutes: 55, signature: "깊은 육수의 평양냉면과 수육·제육 한 접시", description: "을지로 특유의 노포 미식을 경험할 수 있는 오래된 단골 식당", tags: ["soloGourmet", "parentsCare", "familyTrip", "friendsGathering"], missionPrompts: ["맑은 육수에 메밀면이 담긴 평양냉면과 수육 한 접시 클로즈업 찍기", "을지로 노포 감성 가득한 상차림 앞에서 찐 미식 인증샷 남기기"]),
            RoutePlace(id: "euljiro-manseon-hof", regionSlug: "ikseon-euljiro", cluster: "euljiro-hip", parkingWalkMin: 2, parkingNote: "을지로3가 공영주차장 도보 2분", walkDifficulty: "easy", operatingHours: "13:00-24:00", closedDays: [], breakTime: nil, isLargeVenue: false, name: "을지로 노가리 골목 다이닝", category: .restaurant, mealSlot: "dinner", lat: 37.5666, lng: 126.9924, stayMinutes: 65, signature: "숯불 마늘 통닭과 바삭한 먹태·생맥주", description: "밤이 되면 활기가 살아나는 을지로3가 야장 감성 저녁 명소", tags: ["friendsTrip", "friendsGathering", "groupSocial", "workshopMT", "coupleDate"], missionPrompts: ["힙지로 골목 야장 분위기 속에서 숯불 통닭과 하루 완주 건배 샷 찍기", "을지로 네온 불빛이 어우러진 저녁 테이블 하이라이트 인증샷 남기기"])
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

    var isLiveOptimized: Bool {
        solverStatus.contains("ORTOOLS") || solverStatus.contains("SWAPPED_MIN_DETOUR")
    }

    var courseBadge: RouteCourseBadgeKind {
        isLiveOptimized ? .aiOptimized : .curated
    }
}

nonisolated enum RouteCourseBadgeKind: Equatable, Sendable {
    case aiOptimized
    case curated

    var title: String {
        switch self {
        case .aiOptimized: "AI 맞춤 동선"
        case .curated: "큐레이션 코스"
        }
    }

    var iconName: String {
        switch self {
        case .aiOptimized: "sparkles"
        case .curated: "map.fill"
        }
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

nonisolated enum RouteStartTimePreset: String, CaseIterable, Identifiable, Hashable, Sendable {
    case nineAM = "09:00"
    case tenAM = "10:00"
    case elevenAM = "11:00"
    case noon = "12:00"
    case twoPM = "14:00"
    case fourPM = "16:00"
    case fivePM = "17:00"

    var id: String { rawValue }

    var chipTitle: String {
        "\(rawValue) 출발"
    }

    var menuSubtitle: String {
        switch self {
        case .nineAM: "여유로운 이른 오전 출발"
        case .tenAM: "표준 풀코스 (추천)"
        case .elevenAM: "늦은 오전·브런치 흐름"
        case .noon: "점심 식사부터 시작"
        case .twoPM: "오후 관광·카페·저녁 코스"
        case .fourPM: "늦은 오후·노을 산책 코스"
        case .fivePM: "저녁 식사·야간 카페 코스"
        }
    }

    var iconName: String {
        switch self {
        case .nineAM: "sunrise.fill"
        case .tenAM: "sun.max.fill"
        case .elevenAM: "sun.haze.fill"
        case .noon: "fork.knife"
        case .twoPM: "cup.and.saucer.fill"
        case .fourPM: "sunset.fill"
        case .fivePM: "moon.stars.fill"
        }
    }

    static var defaultValue: String {
        RouteStartTimePreset.tenAM.rawValue
    }

    /// HH:MM 문자열을 분 단위로 파싱 (유효하지 않으면 10:00 = 600분 반환)
    static func parseMinutes(_ raw: String) -> Int {
        let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
        guard parts.count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return 10 * 60
        }
        return hour * 60 + minute
    }

    /// 백엔드 허용 범위(08:00~18:00)에 속하는 유효한 출발 시각 문자열인지 확인
    static func isValidStartTime(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              parts[0].count == 2,
              parts[1].count == 2,
              let hour = Int(parts[0]),
              let minute = Int(parts[1]),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return false
        }
        let total = hour * 60 + minute
        return (8 * 60...18 * 60).contains(total)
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

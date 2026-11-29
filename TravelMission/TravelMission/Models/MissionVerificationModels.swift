import CoreLocation
import Foundation

// MARK: - 서울 파일럿 권역 GPS 반경 정책 (골목 150m / 공원·대형 장소 250m)

nonisolated enum MissionVenueRadiusPolicy: Sendable {
    static let defaultAlleyRadiusMeters: Int = 150
    static let largeVenueRadiusMeters: Int = 250

    private static let largeVenuePlaceIDs: Set<String> = [
        "seochon-suseongdong-valley",
        "seochon-tongin-market",
        "buam-seokpajeong-museum",
        "seongsu-seoul-forest",
        "seongsu-understands",
        "seongsu-d-museum",
        "yeonnam-forest-park",
        "mangwon-traditional-market",
        "mangwon-seoul-battleship-park",
        "mangwon-hangang-cafe",
        "jamsil-seokchon-lake",
        "jamsil-seokchon-west-lake",
        "jamsil-museum-of-art",
        "jamsil-olympic-park",
        "ikseon-jongmyo-walk",
        "ikseon-nakwon-arcade",
        "euljiro-sewoon-plaza"
    ]

    private static let largeVenueKeywords: [String] = [
        "공원", "서울숲", "호수", "한강", "숲길", "계곡",
        "광장", "전망대", "시장", "토성", "정원", "타워", "파크"
    ]

    static func isLargeVenue(placeId: String, placeName: String, missionDescription: String) -> Bool {
        if largeVenuePlaceIDs.contains(placeId.lowercased()) {
            return true
        }
        let combined = "\(placeName) \(missionDescription)"
        return largeVenueKeywords.contains { combined.contains($0) }
    }

    static func allowedRadiusMeters(placeId: String, placeName: String, missionDescription: String) -> Int {
        isLargeVenue(placeId: placeId, placeName: placeName, missionDescription: missionDescription)
            ? largeVenueRadiusMeters
            : defaultAlleyRadiusMeters
    }
}

// MARK: - 현장 GPS 상태 모델

nonisolated enum GPSVerificationState: Equatable, Sendable {
    case idle
    case checking
    case withinRadius(distanceMeters: Double, allowedRadiusMeters: Int, coordinate: RouteCoordinatePoint, isSimulated: Bool)
    case outOfRange(distanceMeters: Double, allowedRadiusMeters: Int, coordinate: RouteCoordinatePoint)
    case permissionDenied
    case unavailable(String)

    var isVerified: Bool {
        if case .withinRadius = self { return true }
        return false
    }

    var currentCoordinate: RouteCoordinatePoint? {
        switch self {
        case .withinRadius(_, _, let coord, _), .outOfRange(_, _, let coord):
            return coord
        default:
            return nil
        }
    }

    var distanceMeters: Double? {
        switch self {
        case .withinRadius(let distance, _, _, _), .outOfRange(let distance, _, _):
            return distance
        default:
            return nil
        }
    }

    var isSimulated: Bool {
        if case .withinRadius(_, _, _, let simulated) = self {
            return simulated
        }
        return false
    }
}

// MARK: - 백엔드 POST /api/missions/verify 요청·응답 스키마

nonisolated struct MissionVerifyRequestPayload: Encodable, Sendable {
    let missionId: String
    let roomId: String
    let placeId: String
    let placeName: String
    let placeCategory: String
    let isLargeVenue: Bool
    let missionDescription: String
    let currentLat: Double
    let currentLng: Double
    let targetLat: Double
    let targetLng: Double
    let imageBase64: String
    let mimeType: String

    enum CodingKeys: String, CodingKey {
        case missionId = "mission_id"
        case roomId = "room_id"
        case placeId = "place_id"
        case placeName = "place_name"
        case placeCategory = "place_category"
        case isLargeVenue = "is_large_venue"
        case missionDescription = "mission_description"
        case currentLat = "current_lat"
        case currentLng = "current_lng"
        case targetLat = "target_lat"
        case targetLng = "target_lng"
        case imageBase64 = "image_base64"
        case mimeType = "mime_type"
    }
}

nonisolated enum MissionVerificationStage: String, Codable, Hashable, Sendable {
    case gpsFailed = "gps_failed"
    case aiPassed = "ai_passed"
    case aiFailed = "ai_failed"
    case softLockPassed = "soft_lock_passed"
}

nonisolated struct MissionVerifyResponse: Codable, Hashable, Sendable {
    let passed: Bool
    let comment: String
    let gpsVerified: Bool
    let distanceMeters: Double
    let allowedRadiusMeters: Int
    let verificationStage: MissionVerificationStage
    let softLockApplied: Bool
    let failureCount: Int
    let remainingAttemptsUntilSoftLock: Int
    let aiProvider: String

    enum CodingKeys: String, CodingKey {
        case passed
        case comment
        case gpsVerified = "gps_verified"
        case distanceMeters = "distance_meters"
        case allowedRadiusMeters = "allowed_radius_meters"
        case verificationStage = "verification_stage"
        case softLockApplied = "soft_lock_applied"
        case failureCount = "failure_count"
        case remainingAttemptsUntilSoftLock = "remaining_attempts_until_soft_lock"
        case aiProvider = "ai_provider"
    }
}

// MARK: - 인증 시트 실행 컨텍스트

nonisolated struct MissionVerificationTarget: Identifiable, Hashable, Sendable {
    let mission: RoomMission
    let targetCoordinate: RouteCoordinatePoint
    let isLargeVenue: Bool
    let allowedRadiusMeters: Int

    var id: UUID { mission.id }

    init(mission: RoomMission, stopDetail: RouteStopItem?) {
        self.mission = mission
        if let stopDetail {
            self.targetCoordinate = RouteCoordinatePoint(
                lat: stopDetail.place.lat,
                lng: stopDetail.place.lng
            )
        } else if let fallbackPlace = RoutePlace.seoulSeedPlacesByRegion.values
            .flatMap({ $0 })
            .first(where: { $0.id == mission.placeId }) {
            self.targetCoordinate = RouteCoordinatePoint(
                lat: fallbackPlace.lat,
                lng: fallbackPlace.lng
            )
        } else {
            // 기본 fallback: 서촌 중심 좌표
            self.targetCoordinate = RouteCoordinatePoint(lat: 37.5775, lng: 126.9735)
        }

        self.isLargeVenue = stopDetail?.place.isLargeVenue
            ?? MissionVenueRadiusPolicy.isLargeVenue(
                placeId: mission.placeId,
                placeName: mission.placeName,
                missionDescription: mission.missionContent
            )
        self.allowedRadiusMeters = isLargeVenue
            ? MissionVenueRadiusPolicy.largeVenueRadiusMeters
            : MissionVenueRadiusPolicy.defaultAlleyRadiusMeters
    }
}

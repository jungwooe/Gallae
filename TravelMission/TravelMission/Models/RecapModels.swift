import Foundation
import UIKit

// MARK: - 미션 인증 사진 메타데이터 (로컬 & 향후 Cloudflare R2 공용 스키마)

nonisolated struct MissionPhotoRecord: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let roomId: UUID
    let missionId: UUID
    let dayNumber: Int
    let stopOrder: Int
    let placeId: String
    let placeName: String
    let category: PlaceCategory
    let missionContent: String
    let aiComment: String?
    let capturedBy: String
    let capturedAt: Date
    /// 로컬 파일명 또는 향후 Cloudflare R2 Object Key (`rooms/{roomId}/missions/{id}.jpg`)
    let storageKey: String
    /// Cloudflare R2 업로드 완료 시 발급되는 공개/서명 URL (로컬 프로토타입 단계에서는 nil)
    var remoteURLString: String?

    var formattedTime: String {
        Self.timeFormatter.string(from: capturedAt)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

// MARK: - 리캡 슬라이드쇼 화면 표시 아이템

struct RecapSlideItem: Identifiable, Hashable {
    let record: MissionPhotoRecord
    let image: UIImage

    var id: UUID { record.id }

    static func == (lhs: RecapSlideItem, rhs: RecapSlideItem) -> Bool {
        lhs.record == rhs.record
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(record)
    }
}

// MARK: - 트랜지션 스타일

nonisolated enum RecapTransitionStyle: String, CaseIterable, Identifiable, Sendable {
    case crossDissolve
    case kenBurns
    case filmSlide

    var id: String { rawValue }

    var title: String {
        switch self {
        case .crossDissolve: "크로스 디졸브"
        case .kenBurns: "켄 번즈 줌"
        case .filmSlide: "필름 슬라이드"
        }
    }

    var iconName: String {
        switch self {
        case .crossDissolve: "sparkles"
        case .kenBurns: "viewfinder"
        case .filmSlide: "film.stack"
        }
    }
}

// MARK: - 리캡 배경 음악 트랙 (AVFoundation 로컬 신디사이저 기반)

nonisolated enum RecapMusicTrack: String, CaseIterable, Identifiable, Sendable {
    case seochonAcoustic
    case seongsuCityPop
    case hangangSunsetPiano
    case silent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .seochonAcoustic: "서촌 산책"
        case .seongsuCityPop: "성수 칠"
        case .hangangSunsetPiano: "한강 노을"
        case .silent: "무음"
        }
    }

    var subtitle: String {
        switch self {
        case .seochonAcoustic: "따뜻한 어쿠스틱 코드"
        case .seongsuCityPop: "경쾌한 시티팝 신스"
        case .hangangSunsetPiano: "잔잔한 로파이 피아노"
        case .silent: "배경 음악 없이 재생"
        }
    }

    var iconName: String {
        switch self {
        case .seochonAcoustic: "guitars.fill"
        case .seongsuCityPop: "waveform.path.ecg"
        case .hangangSunsetPiano: "pianokeys"
        case .silent: "speaker.slash.fill"
        }
    }

    var hasAudio: Bool { self != .silent }
}

// MARK: - 리캡 미디어 필터링 정책 (`skipped` 미션 자동 제외)

nonisolated enum RecapMediaFilter: Sendable {
    /// `skipped` 상태 미션에 연결된 사진 레코드를 자동으로 제외하고 정렬된 유효 사진 레코드만 반환합니다.
    static func eligiblePhotoRecords(
        from records: [MissionPhotoRecord],
        missions: [RoomMission]
    ) -> [MissionPhotoRecord] {
        let skippedMissionIDs = Set(missions.filter(\.isSkipped).map(\.id))
        return records
            .filter { !skippedMissionIDs.contains($0.missionId) }
            .sorted { ($0.dayNumber, $0.stopOrder, $0.capturedAt) < ($1.dayNumber, $1.stopOrder, $1.capturedAt) }
    }

    /// 이미 로드된 `RecapSlideItem` 배열에서 `skipped` 미션 항목을 제거합니다.
    static func eligibleSlides(
        from slides: [RecapSlideItem],
        missions: [RoomMission]
    ) -> [RecapSlideItem] {
        let skippedMissionIDs = Set(missions.filter(\.isSkipped).map(\.id))
        return slides.filter { !skippedMissionIDs.contains($0.record.missionId) }
    }

    /// 리캡 생성 대상이 될 수 있는 완료(`completed`) 미션만 반환합니다 (`skipped`/`pending` 제외).
    static func eligibleMissionsForRecap(from missions: [RoomMission]) -> [RoomMission] {
        missions
            .filter(\.isCompleted)
            .sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
    }

    /// 완료된 미션 사진이 1장 이상 있는지 여부 (0장이면 리캡 생성 대신 안내 문구 표시).
    static func canGenerateRecap(
        photoRecords: [MissionPhotoRecord],
        missions: [RoomMission]
    ) -> Bool {
        !eligiblePhotoRecords(from: photoRecords, missions: missions).isEmpty
    }
}

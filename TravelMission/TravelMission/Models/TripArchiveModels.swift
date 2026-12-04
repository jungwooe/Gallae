import Foundation
import SwiftData
import SwiftUI

// MARK: - SwiftData 모델: 아카이브된 여행 (바이너리 미저장 · 경로/키 참조 전용)

/// 여행 종료 또는 리캡 생성 완료 시 '내 여행 기록함'에 영구 보존되는 여행 엔티티.
/// 스토리지 분리 원칙에 따라 이미지·MP4 바이너리를 직접 저장하지 않고,
/// `MissionMediaStoring`(`LocalMissionMediaStorage` / 향후 `CloudflareR2MediaStorage`)의
/// 상대 경로·스토리지 키·원격 URL 문자열만 보관합니다.
@Model
final class ArchivedTrip {
    var id: UUID
    var roomId: UUID
    var title: String
    var regionSlug: String
    var regionName: String
    var inviteCode: String
    var transportRawValue: String
    var durationRawValue: String
    var partySizeRawValue: String
    var relationshipTitle: String
    var companionNames: [String]
    var startedAt: Date
    var completedAt: Date
    var totalDays: Int
    var totalDistanceKm: Double
    var totalMissionCount: Int
    var completedMissionCount: Int
    var skippedMissionCount: Int = 0

    /// 대표 커버 사진의 로컬 상대 경로 (`TravelMissionMedia/{roomId}/{file}.jpg`)
    var coverPhotoRelativePath: String?
    /// 향후 Cloudflare R2 전환 시 대표 커버 사진 원격 URL
    var coverPhotoRemoteURLString: String?

    /// 생성된 리캡 MP4 영상의 로컬 상대 경로 (`TravelMissionMedia/{roomId}/recap_....mp4`)
    var recapVideoRelativePath: String?
    /// 향후 Cloudflare R2 전환 시 리캡 MP4 원격 URL
    var recapVideoRemoteURLString: String?
    var recapTransitionRawValue: String?
    var recapMusicRawValue: String?

    /// `#if DEBUG` 샘플 생성기로 만들어진 테스트 기록 여부
    var isDebugSample: Bool

    @Relationship(deleteRule: .cascade, inverse: \ArchivedMissionRecord.trip)
    var missionRecords: [ArchivedMissionRecord]

    init(
        id: UUID = UUID(),
        roomId: UUID,
        title: String,
        regionSlug: String,
        regionName: String,
        inviteCode: String,
        transportRawValue: String,
        durationRawValue: String,
        partySizeRawValue: String,
        relationshipTitle: String,
        companionNames: [String],
        startedAt: Date,
        completedAt: Date = Date(),
        totalDays: Int,
        totalDistanceKm: Double,
        totalMissionCount: Int,
        completedMissionCount: Int,
        skippedMissionCount: Int = 0,
        coverPhotoRelativePath: String? = nil,
        coverPhotoRemoteURLString: String? = nil,
        recapVideoRelativePath: String? = nil,
        recapVideoRemoteURLString: String? = nil,
        recapTransitionRawValue: String? = nil,
        recapMusicRawValue: String? = nil,
        isDebugSample: Bool = false,
        missionRecords: [ArchivedMissionRecord] = []
    ) {
        self.id = id
        self.roomId = roomId
        self.title = title
        self.regionSlug = regionSlug
        self.regionName = regionName
        self.inviteCode = inviteCode
        self.transportRawValue = transportRawValue
        self.durationRawValue = durationRawValue
        self.partySizeRawValue = partySizeRawValue
        self.relationshipTitle = relationshipTitle
        self.companionNames = companionNames
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.totalDays = totalDays
        self.totalDistanceKm = totalDistanceKm
        self.totalMissionCount = totalMissionCount
        self.completedMissionCount = completedMissionCount
        self.skippedMissionCount = skippedMissionCount
        self.coverPhotoRelativePath = coverPhotoRelativePath
        self.coverPhotoRemoteURLString = coverPhotoRemoteURLString
        self.recapVideoRelativePath = recapVideoRelativePath
        self.recapVideoRemoteURLString = recapVideoRemoteURLString
        self.recapTransitionRawValue = recapTransitionRawValue
        self.recapMusicRawValue = recapMusicRawValue
        self.isDebugSample = isDebugSample
        self.missionRecords = missionRecords
    }

    // MARK: - 파생 표시 프로퍼티

    var sortedMissionRecords: [ArchivedMissionRecord] {
        missionRecords.sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
    }

    var photoMissionRecords: [ArchivedMissionRecord] {
        sortedMissionRecords.filter { !$0.isSkipped && $0.hasPhoto }
    }

    var resolvedMissionCount: Int {
        min(totalMissionCount, completedMissionCount + skippedMissionCount)
    }

    var isFullyResolved: Bool {
        totalMissionCount > 0 && resolvedMissionCount >= totalMissionCount
    }

    var availableDayNumbers: [Int] {
        let days = Set(missionRecords.map(\.dayNumber))
        if days.isEmpty {
            return Array(1...max(1, totalDays))
        }
        return days.sorted()
    }

    var transportMode: TransportMode? {
        TransportMode(rawValue: transportRawValue)
    }

    var tripDuration: TripDuration? {
        TripDuration(rawValue: durationRawValue)
    }

    var partySize: PartySize? {
        PartySize(rawValue: partySizeRawValue)
    }

    var recapTransition: RecapTransitionStyle? {
        recapTransitionRawValue.flatMap(RecapTransitionStyle.init(rawValue:))
    }

    var recapMusic: RecapMusicTrack? {
        recapMusicRawValue.flatMap(RecapMusicTrack.init(rawValue:))
    }

    var completionRatio: Double {
        guard totalMissionCount > 0 else { return 0 }
        return min(1.0, Double(resolvedMissionCount) / Double(totalMissionCount))
    }

    var completionPercentage: Int {
        Int((completionRatio * 100).rounded())
    }

    var resolvedRecapVideoURL: URL? {
        ArchivedMediaResolver.resolveVideoURL(
            relativePath: recapVideoRelativePath,
            remoteURLString: recapVideoRemoteURLString
        )
    }

    var hasRecapVideo: Bool {
        resolvedRecapVideoURL != nil
    }

    var primaryCoverPhotoPath: String? {
        if let coverPhotoRelativePath, !coverPhotoRelativePath.isEmpty {
            return coverPhotoRelativePath
        }
        return photoMissionRecords.first?.photoRelativePath
    }

    var primaryCoverRemoteURL: String? {
        if let coverPhotoRemoteURLString, !coverPhotoRemoteURLString.isEmpty {
            return coverPhotoRemoteURLString
        }
        return photoMissionRecords.first?.photoRemoteURLString
    }

    var formattedDate: String {
        Self.koreanDateFormatter.string(from: completedAt)
    }

    var formattedShortDate: String {
        Self.shortDateFormatter.string(from: completedAt)
    }

    var formattedDistance: String {
        String(format: "%.1fkm", totalDistanceKm)
    }

    var conditionSummary: String {
        var parts: [String] = []
        if let transport = transportMode { parts.append(transport.title) }
        if let duration = tripDuration { parts.append(duration.title) }
        if !relationshipTitle.isEmpty { parts.append(relationshipTitle) }
        return parts.joined(separator: " · ")
    }

    var companionSummaryText: String {
        guard !companionNames.isEmpty else { return "혼자 떠난 여행" }
        if companionNames.count == 1 {
            return companionNames[0]
        }
        return companionNames.joined(separator: ", ")
    }

    private static let koreanDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy년 M월 d일 (E)"
        return formatter
    }()

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy.MM.dd"
        return formatter
    }()
}

// MARK: - SwiftData 모델: 아카이브된 코스 스팟 및 미션 기록

/// 여행 코스 내 개별 스팟의 타임라인·미션 완료 여부·인증 사진 참조 경로를 보관합니다.
@Model
final class ArchivedMissionRecord {
    var id: UUID
    var missionId: UUID
    var dayNumber: Int
    var stopOrder: Int
    var placeId: String
    var placeName: String
    var categoryRawValue: String
    var arrivalTime: String
    var departureTime: String
    var travelMinutesFromPrevious: Int
    var travelModeRawValue: String
    var missionContent: String
    var statusRawValue: String = RoomMissionStatus.pending.rawValue
    var isCompleted: Bool
    var completedBy: String?
    var completedAt: Date?
    var skipReason: String?
    var skippedBy: String?
    var skippedAt: Date?
    var aiComment: String?
    var verificationModeRawValue: String?

    /// `MissionPhotoRecord.storageKey` (파일명 또는 향후 R2 Object Key)
    var photoStorageKey: String?
    /// Application Support 기준 로컬 상대 경로 (`TravelMissionMedia/{roomId}/{file}.jpg`)
    var photoRelativePath: String?
    /// 향후 Cloudflare R2 업로드 완료 시 저장되는 원격 URL 문자열
    var photoRemoteURLString: String?

    var trip: ArchivedTrip?

    init(
        id: UUID = UUID(),
        missionId: UUID = UUID(),
        dayNumber: Int,
        stopOrder: Int,
        placeId: String,
        placeName: String,
        categoryRawValue: String,
        arrivalTime: String,
        departureTime: String,
        travelMinutesFromPrevious: Int = 0,
        travelModeRawValue: String = SegmentTravelMode.none.rawValue,
        missionContent: String,
        statusRawValue: String? = nil,
        isCompleted: Bool,
        completedBy: String? = nil,
        completedAt: Date? = nil,
        skipReason: String? = nil,
        skippedBy: String? = nil,
        skippedAt: Date? = nil,
        aiComment: String? = nil,
        verificationModeRawValue: String? = nil,
        photoStorageKey: String? = nil,
        photoRelativePath: String? = nil,
        photoRemoteURLString: String? = nil,
        trip: ArchivedTrip? = nil
    ) {
        self.id = id
        self.missionId = missionId
        self.dayNumber = dayNumber
        self.stopOrder = stopOrder
        self.placeId = placeId
        self.placeName = placeName
        self.categoryRawValue = categoryRawValue
        self.arrivalTime = arrivalTime
        self.departureTime = departureTime
        self.travelMinutesFromPrevious = travelMinutesFromPrevious
        self.travelModeRawValue = travelModeRawValue
        self.missionContent = missionContent
        let resolvedStatus: RoomMissionStatus = statusRawValue.flatMap(RoomMissionStatus.init(rawValue:))
            ?? (isCompleted ? .completed : .pending)
        self.statusRawValue = resolvedStatus.rawValue
        self.isCompleted = (resolvedStatus == .completed)
        self.completedBy = resolvedStatus == .completed ? completedBy : nil
        self.completedAt = resolvedStatus == .completed ? completedAt : nil
        self.skipReason = resolvedStatus == .skipped ? skipReason : nil
        self.skippedBy = resolvedStatus == .skipped ? skippedBy : nil
        self.skippedAt = resolvedStatus == .skipped ? skippedAt : nil
        self.aiComment = resolvedStatus == .skipped ? nil : aiComment
        self.verificationModeRawValue = resolvedStatus == .completed ? verificationModeRawValue : nil
        self.photoStorageKey = resolvedStatus == .skipped ? nil : photoStorageKey
        self.photoRelativePath = resolvedStatus == .skipped ? nil : photoRelativePath
        self.photoRemoteURLString = resolvedStatus == .skipped ? nil : photoRemoteURLString
        self.trip = trip
    }

    var missionStatus: RoomMissionStatus {
        if let parsed = RoomMissionStatus(rawValue: statusRawValue) {
            if parsed == .pending && isCompleted {
                return .completed
            }
            return parsed
        }
        return isCompleted ? .completed : .pending
    }

    var isSkipped: Bool {
        missionStatus == .skipped
    }

    var isPhotoOnlyVerified: Bool {
        verificationModeRawValue == MissionVerificationMode.photoOnly.rawValue
    }

    var category: PlaceCategory {
        PlaceCategory(rawValue: categoryRawValue) ?? .attraction
    }

    var travelMode: SegmentTravelMode {
        SegmentTravelMode(rawValue: travelModeRawValue) ?? .none
    }

    var hasPhoto: Bool {
        guard !isSkipped else { return false }
        let hasLocal = photoRelativePath.map { !$0.isEmpty } ?? false
        let hasRemote = photoRemoteURLString.map { !$0.isEmpty } ?? false
        return hasLocal || hasRemote
    }

    var formattedTimeRange: String {
        guard !arrivalTime.isEmpty, !departureTime.isEmpty else { return "" }
        return "\(arrivalTime)–\(departureTime)"
    }

    var formattedCompletedTime: String? {
        guard let completedAt else { return nil }
        return Self.timeFormatter.string(from: completedAt)
    }

    var formattedSkippedTime: String? {
        guard let skippedAt else { return nil }
        return Self.timeFormatter.string(from: skippedAt)
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

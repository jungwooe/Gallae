import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import SwiftData
import UIKit

// MARK: - 아카이브 미디어 경로 복원 및 오프-메인스레드 다운샘플링 로더

/// SwiftData에 저장된 로컬 상대 경로 또는 향후 Cloudflare R2 원격 URL을
/// 실제 파일 URL 및 다운샘플링된 `UIImage`로 해석하는 헬퍼.
enum ArchivedMediaResolver {
    /// 로컬 상대 경로를 우선 확인하고, 파일이 없으면 원격 URL(Cloudflare R2)로 폴백합니다.
    nonisolated static func resolveLocalFileURL(relativePath: String?) -> URL? {
        guard let relativePath, !relativePath.isEmpty,
              let url = LocalMissionMediaStorage.resolveLocalURL(relativePath: relativePath),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    nonisolated static func resolveVideoURL(relativePath: String?, remoteURLString: String?) -> URL? {
        if let localURL = resolveLocalFileURL(relativePath: relativePath) {
            return localURL
        }
        if let remoteURLString, !remoteURLString.isEmpty, let remoteURL = URL(string: remoteURLString) {
            return remoteURL
        }
        return nil
    }

    static func loadDownsampledImage(
        relativePath: String?,
        remoteURLString: String?,
        targetSize: CGSize,
        displayScale: CGFloat
    ) async -> UIImage? {
        await ArchivedImageCacheActor.shared.loadImage(
            relativePath: relativePath,
            remoteURLString: remoteURLString,
            targetSize: targetSize,
            displayScale: displayScale
        )
    }

    static func invalidateCache(forRelativePath relativePath: String?) async {
        guard let relativePath, !relativePath.isEmpty else { return }
        await ArchivedImageCacheActor.shared.removeEntries(containing: relativePath)
    }
}

private actor ArchivedImageCacheActor {
    static let shared = ArchivedImageCacheActor()

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 80
        return cache
    }()

    private var cachedKeys: Set<String> = []

    func loadImage(
        relativePath: String?,
        remoteURLString: String?,
        targetSize: CGSize,
        displayScale: CGFloat
    ) async -> UIImage? {
        let maxPixel = max(64, Int((max(targetSize.width, targetSize.height) * max(1, displayScale)).rounded()))
        let sourceKey = relativePath ?? remoteURLString ?? ""
        guard !sourceKey.isEmpty else { return nil }

        let cacheKey = "\(sourceKey)#\(maxPixel)"
        if let cached = cache.object(forKey: cacheKey as NSString) {
            return cached
        }

        // 1) 로컬 파일 우선 로드
        if let localURL = ArchivedMediaResolver.resolveLocalFileURL(relativePath: relativePath),
           let image = downsample(fileURL: localURL, maxPixelSize: maxPixel) {
            cache.setObject(image, forKey: cacheKey as NSString)
            cachedKeys.insert(cacheKey)
            return image
        }

        // 2) Cloudflare R2 등 원격 URL 폴백
        if let remoteURLString, let remoteURL = URL(string: remoteURLString),
           let (data, response) = try? await URLSession.shared.data(from: remoteURL),
           let http = response as? HTTPURLResponse,
           (200...299).contains(http.statusCode),
           let image = downsample(data: data, maxPixelSize: maxPixel) {
            cache.setObject(image, forKey: cacheKey as NSString)
            cachedKeys.insert(cacheKey)
            return image
        }

        return nil
    }

    func removeEntries(containing fragment: String) {
        let matching = cachedKeys.filter { $0.contains(fragment) }
        for key in matching {
            cache.removeObject(forKey: key as NSString)
            cachedKeys.remove(key)
        }
    }

    private func downsample(fileURL: URL, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        return makeThumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    private func downsample(data: Data, maxPixelSize: Int) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        return makeThumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    private func makeThumbnail(from source: CGImageSource, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - SwiftData 여행 기록함 자동 아카이브 & 삭제 서비스

enum TripArchiveService {
    /// 현재 진행/완료된 방의 여행 정보, 코스 타임라인, 미션 사진 경로, 리캡 MP4 경로를
    /// SwiftData(`ArchivedTrip`, `ArchivedMissionRecord`)에 자동 저장(Upsert)합니다.
    @discardableResult
    static func archiveCompletedTrip(
        room: TravelRoom,
        members: [RoomMember],
        missions: [RoomMission],
        slides: [RecapSlideItem],
        verificationComments: [UUID: String],
        verificationModes: [UUID: MissionVerificationMode] = [:],
        recapVideoURL: URL?,
        transition: RecapTransitionStyle?,
        musicTrack: RecapMusicTrack?,
        mediaStorage: any MissionMediaStoring,
        modelContext: ModelContext
    ) async throws -> ArchivedTrip {
        let skippedMissionIDs = Set(missions.filter(\.isSkipped).map(\.id))

        // 1) 이미 로컬/원격 스토리지에 저장된 사진 레코드 불러오기 (skipped 미션은 자동 제외)
        var persistedPhotos = RecapMediaFilter.eligiblePhotoRecords(
            from: (try? await mediaStorage.loadPhotoRecords(for: room.id)) ?? [],
            missions: missions
        )
        var photoByMissionId: [UUID: MissionPhotoRecord] = [:]
        for record in persistedPhotos {
            photoByMissionId[record.missionId] = record
        }

        // 2) 슬라이드쇼에 포함되었지만 아직 디스크에 미저장된 엽서/스냅이 있다면
        //    MissionMediaStoring을 통해 파일로 보존해 기록함 상세에서도 안정적으로 표시
        for slide in slides where !skippedMissionIDs.contains(slide.record.missionId) {
            if photoByMissionId[slide.record.missionId] == nil,
               let jpegData = slide.image.jpegData(compressionQuality: 0.84) {
                if let saved = try? await mediaStorage.saveMissionPhoto(jpegData: jpegData, metadata: slide.record) {
                    persistedPhotos.append(saved)
                    photoByMissionId[saved.missionId] = saved
                }
            }
        }

        // 3) 리캡 MP4 경로 정규화 (로컬 상대 경로 또는 향후 R2 원격 URL)
        var videoRelativePath: String?
        var videoRemoteURLString: String?
        if let recapVideoURL {
            if recapVideoURL.isFileURL {
                if let relative = LocalMissionMediaStorage.relativePath(fromLocalURL: recapVideoURL) {
                    videoRelativePath = relative
                } else if FileManager.default.fileExists(atPath: recapVideoURL.path),
                          let storedURL = try? await mediaStorage.uploadRecapVideo(localFileURL: recapVideoURL, roomId: room.id) {
                    if storedURL.isFileURL {
                        videoRelativePath = LocalMissionMediaStorage.relativePath(fromLocalURL: storedURL)
                    } else {
                        videoRemoteURLString = storedURL.absoluteString
                    }
                }
            } else {
                videoRemoteURLString = recapVideoURL.absoluteString
            }
        }

        // 4) 동행자 이름 목록 정리 (중복 제거, 호스트 우선)
        var companionNames: [String] = []
        let sortedMembers = members.sorted { lhs, rhs in
            if lhs.isHost != rhs.isHost { return lhs.isHost }
            return lhs.joinedAt < rhs.joinedAt
        }
        for member in sortedMembers {
            let trimmed = member.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !companionNames.contains(trimmed) {
                companionNames.append(trimmed)
            }
        }

        // 5) 코스 스팟 Lookup 테이블 구성
        var stopByKey: [String: RouteStopItem] = [:]
        for day in room.itinerary.days {
            for stop in day.stops {
                stopByKey["\(day.dayNumber)#\(stop.place.id)"] = stop
            }
        }

        let sortedMissions = missions.sorted { ($0.dayNumber, $0.stopOrder) < ($1.dayNumber, $1.stopOrder) }
        var archivedRecords: [ArchivedMissionRecord] = []
        var firstCoverRelativePath: String?
        var firstCoverRemoteURL: String?

        for mission in sortedMissions {
            let stop = stopByKey["\(mission.dayNumber)#\(mission.placeId)"]
            let photo = mission.isSkipped ? nil : photoByMissionId[mission.id]
            let relativePath = photo.map { LocalMissionMediaStorage.relativePath(roomId: $0.roomId, fileName: $0.storageKey) }
            let remoteURL = photo?.remoteURLString

            if !mission.isSkipped {
                if firstCoverRelativePath == nil, let relativePath, !relativePath.isEmpty {
                    firstCoverRelativePath = relativePath
                }
                if firstCoverRemoteURL == nil, let remoteURL, !remoteURL.isEmpty {
                    firstCoverRemoteURL = remoteURL
                }
            }

            let comment = mission.isSkipped ? nil : (verificationComments[mission.id] ?? photo?.aiComment)
            let record = ArchivedMissionRecord(
                missionId: mission.id,
                dayNumber: mission.dayNumber,
                stopOrder: mission.stopOrder,
                placeId: mission.placeId,
                placeName: mission.placeName,
                categoryRawValue: mission.category.rawValue,
                arrivalTime: stop?.arrivalTime ?? "",
                departureTime: stop?.departureTime ?? "",
                travelMinutesFromPrevious: stop?.travelMinutesFromPrev ?? 0,
                travelModeRawValue: (stop?.travelModeFromPrev ?? .none).rawValue,
                missionContent: mission.missionContent,
                statusRawValue: mission.status.rawValue,
                isCompleted: mission.isCompleted,
                completedBy: mission.isCompleted ? (mission.completedBy ?? photo?.capturedBy) : nil,
                completedAt: mission.isCompleted ? (mission.completedAt ?? photo?.capturedAt) : nil,
                skipReason: mission.skipReason,
                skippedBy: mission.skippedBy,
                skippedAt: mission.skippedAt,
                aiComment: comment,
                verificationModeRawValue: mission.isCompleted ? verificationModes[mission.id]?.rawValue : nil,
                photoStorageKey: photo?.storageKey,
                photoRelativePath: relativePath,
                photoRemoteURLString: remoteURL
            )
            archivedRecords.append(record)
        }

        // 6) 같은 방(roomId)이 이미 아카이브되어 있으면 중복 생성 대신 최신 상태로 갱신(Upsert)
        let targetRoomId = room.id
        let descriptor = FetchDescriptor<ArchivedTrip>(
            predicate: #Predicate<ArchivedTrip> { $0.roomId == targetRoomId }
        )
        let existingTrip = (try? modelContext.fetch(descriptor))?.first

        let tripTitle = "\(room.regionName) \(room.itinerary.duration.title)"
        let completedCount = sortedMissions.filter(\.isCompleted).count
        let skippedCount = sortedMissions.filter(\.isSkipped).count

        if let existingTrip {
            existingTrip.title = tripTitle
            existingTrip.regionSlug = room.regionSlug
            existingTrip.regionName = room.regionName
            existingTrip.inviteCode = room.inviteCode
            existingTrip.transportRawValue = room.itinerary.transport.rawValue
            existingTrip.durationRawValue = room.itinerary.duration.rawValue
            existingTrip.partySizeRawValue = room.itinerary.partySize.rawValue
            existingTrip.relationshipTitle = room.itinerary.relationshipDisplayTitle
            if !companionNames.isEmpty {
                existingTrip.companionNames = companionNames
            }
            existingTrip.completedAt = Date()
            existingTrip.totalDays = room.itinerary.totalDays
            existingTrip.totalDistanceKm = room.itinerary.totalDistanceKm
            existingTrip.totalMissionCount = sortedMissions.count
            existingTrip.completedMissionCount = completedCount
            existingTrip.skippedMissionCount = skippedCount
            if let firstCoverRelativePath {
                existingTrip.coverPhotoRelativePath = firstCoverRelativePath
            }
            if let firstCoverRemoteURL {
                existingTrip.coverPhotoRemoteURLString = firstCoverRemoteURL
            }
            if let videoRelativePath {
                existingTrip.recapVideoRelativePath = videoRelativePath
            }
            if let videoRemoteURLString {
                existingTrip.recapVideoRemoteURLString = videoRemoteURLString
            }
            if let transition {
                existingTrip.recapTransitionRawValue = transition.rawValue
            }
            if let musicTrack {
                existingTrip.recapMusicRawValue = musicTrack.rawValue
            }

            // 기존 자식 레코드 교체
            for oldRecord in existingTrip.missionRecords {
                modelContext.delete(oldRecord)
            }
            existingTrip.missionRecords = archivedRecords
            for record in archivedRecords {
                record.trip = existingTrip
            }

            try modelContext.save()
            return existingTrip
        } else {
            let newTrip = ArchivedTrip(
                roomId: room.id,
                title: tripTitle,
                regionSlug: room.regionSlug,
                regionName: room.regionName,
                inviteCode: room.inviteCode,
                transportRawValue: room.itinerary.transport.rawValue,
                durationRawValue: room.itinerary.duration.rawValue,
                partySizeRawValue: room.itinerary.partySize.rawValue,
                relationshipTitle: room.itinerary.relationshipDisplayTitle,
                companionNames: companionNames,
                startedAt: room.createdAt,
                completedAt: Date(),
                totalDays: room.itinerary.totalDays,
                totalDistanceKm: room.itinerary.totalDistanceKm,
                totalMissionCount: sortedMissions.count,
                completedMissionCount: completedCount,
                skippedMissionCount: skippedCount,
                coverPhotoRelativePath: firstCoverRelativePath,
                coverPhotoRemoteURLString: firstCoverRemoteURL,
                recapVideoRelativePath: videoRelativePath,
                recapVideoRemoteURLString: videoRemoteURLString,
                recapTransitionRawValue: transition?.rawValue,
                recapMusicRawValue: musicTrack?.rawValue,
                isDebugSample: false,
                missionRecords: archivedRecords
            )
            for record in archivedRecords {
                record.trip = newTrip
            }
            modelContext.insert(newTrip)
            try modelContext.save()
            return newTrip
        }
    }

    /// 아카이브된 여행을 삭제하고, 다른 아카이브가 참조하지 않는 로컬 미디어 파일을 안전하게 정리합니다.
    static func deleteTrip(_ trip: ArchivedTrip, in modelContext: ModelContext) async {
        let roomId = trip.roomId
        let photoPaths = trip.missionRecords.compactMap(\.photoRelativePath)
        let coverPath = trip.coverPhotoRelativePath

        modelContext.delete(trip)
        try? modelContext.save()

        // 이미지 캐시 무효화
        await ArchivedMediaResolver.invalidateCache(forRelativePath: coverPath)
        for path in photoPaths {
            await ArchivedMediaResolver.invalidateCache(forRelativePath: path)
        }

        // 같은 roomId를 참조하는 다른 아카이브가 없을 때만 로컬 디렉터리 정리
        let descriptor = FetchDescriptor<ArchivedTrip>(
            predicate: #Predicate<ArchivedTrip> { $0.roomId == roomId }
        )
        let remainingCount = (try? modelContext.fetchCount(descriptor)) ?? 0
        if remainingCount == 0 {
            await LocalMissionMediaStorage.shared.deleteRoomMedia(roomId: roomId)
        }
    }

    /// 리캡 영상이 아직 없는 아카이브 여행에서 저장된 사진으로 MP4 영상을 즉시 합성하고 연결합니다.
    static func generateAndAttachRecapVideo(
        for trip: ArchivedTrip,
        transition: RecapTransitionStyle = .kenBurns,
        musicTrack: RecapMusicTrack = .seochonAcoustic,
        mediaStorage: (any MissionMediaStoring)? = nil,
        modelContext: ModelContext,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let storage = mediaStorage ?? LocalMissionMediaStorage.shared
        let records = trip.photoMissionRecords
        var exportInputs: [RecapVideoExporter.ExportSlideInput] = []

        for record in records {
            if let localURL = ArchivedMediaResolver.resolveLocalFileURL(relativePath: record.photoRelativePath),
               let jpegData = try? Data(contentsOf: localURL) {
                exportInputs.append(
                    RecapVideoExporter.ExportSlideInput(
                        placeName: record.placeName,
                        regionName: trip.regionName,
                        dayNumber: record.dayNumber,
                        stopOrder: record.stopOrder,
                        aiComment: record.aiComment,
                        capturedBy: record.completedBy ?? trip.companionNames.first ?? "여행자",
                        jpegData: jpegData
                    )
                )
            }
        }

        let exportedTempURL = try await RecapVideoExporter.shared.exportRecapMP4(
            slides: exportInputs,
            regionTitle: trip.regionName,
            transition: transition,
            musicTrack: musicTrack,
            onProgress: onProgress
        )

        let storedURL = (try? await storage.uploadRecapVideo(localFileURL: exportedTempURL, roomId: trip.roomId)) ?? exportedTempURL
        if storedURL.isFileURL {
            trip.recapVideoRelativePath = LocalMissionMediaStorage.relativePath(fromLocalURL: storedURL)
        } else {
            trip.recapVideoRemoteURLString = storedURL.absoluteString
        }
        trip.recapTransitionRawValue = transition.rawValue
        trip.recapMusicRawValue = musicTrack.rawValue
        try modelContext.save()
        return storedURL
    }
}

// MARK: - 시뮬레이터 검증용 DEBUG 전용 샘플 완료 여행 생성기 (Release 빌드 자동 제외)

#if DEBUG
enum TripArchiveSampleFactory {
    private struct SampleTemplate {
        let regionSlug: String
        let regionName: String
        let title: String
        let transport: TransportMode
        let duration: TripDuration
        let partySize: PartySize
        let relationship: String
        let companions: [String]
        let totalDays: Int
        let totalDistanceKm: Double
        let aiComments: [String]
    }

    private static let templates: [SampleTemplate] = [
        SampleTemplate(
            regionSlug: "seochon-buamdong",
            regionName: "서촌·부암동",
            title: "서촌·부암동 가을 감성 산책",
            transport: .walking,
            duration: .dayTrip,
            partySize: .duo,
            relationship: "연인 데이트",
            companions: ["정우", "지민"],
            totalDays: 1,
            totalDistanceKm: 4.8,
            aiComments: [
                "통의동 붉은 벽돌과 빛이 어우러진 완벽한 오프닝 컷이에요!",
                "엽전 도시락에 정성껏 담은 시장 반찬이 군침 돌게 찍혔어요.",
                "인왕산 자락 기린교의 고즈넉한 계곡 분위기가 그대로 담겼네요.",
                "아인슈페너 크림 건배 샷! 서촌 오후의 여유가 느껴져요."
            ]
        ),
        SampleTemplate(
            regionSlug: "seongsu-seoulforest",
            regionName: "성수·서울숲",
            title: "성수·서울숲 주말 취향 탐험",
            transport: .publicTransit,
            duration: .oneNightTwoDays,
            partySize: .smallGroup,
            relationship: "친구 여행",
            companions: ["정우", "민수", "서연"],
            totalDays: 2,
            totalDistanceKm: 7.4,
            aiComments: [
                "거울연못에 비친 서울숲 초록빛이 영화 한 장면처럼 담겼어요!",
                "서울숲 통창 너머로 즐기는 핸드드립 무드가 정말 근사해요.",
                "연무장길 붉은 벽돌 팝업 앞 스트리트 스냅이 힙하게 나왔네요!",
                "눈꽃 슈가파우더 팡도르 비주얼이 최고예요.",
                "정갈한 한식 한 상으로 완벽하게 마무리한 성수 코스네요!"
            ]
        ),
        SampleTemplate(
            regionSlug: "yeonnam-mangwon",
            regionName: "연남·망원",
            title: "연남·망원 노을 미식 로드",
            transport: .walking,
            duration: .dayTrip,
            partySize: .duo,
            relationship: "친구 여행",
            companions: ["정우", "하은"],
            totalDays: 1,
            totalDistanceKm: 5.3,
            aiComments: [
                "경의선숲길 산책로의 여유로운 햇살이 잘 담겼어요.",
                "빈티지 디저트 테이블 플랫레이 구도가 엽서처럼 예쁘네요!",
                "망원시장 간식 투어 성공! 활기찬 골목 분위기가 살아있어요.",
                "한강 노을빛과 성산대교 실루엣이 오늘 여행의 하이라이트예요."
            ]
        ),
        SampleTemplate(
            regionSlug: "jamsil-songridangil",
            regionName: "잠실·송리단길",
            title: "잠실·송리단길 호수 산책 기록",
            transport: .publicTransit,
            duration: .dayTrip,
            partySize: .smallGroup,
            relationship: "가족 여행",
            companions: ["정우", "수진", "도윤"],
            totalDays: 1,
            totalDistanceKm: 4.2,
            aiComments: [
                "석촌호수 수변 데크와 도심 스카이라인이 시원하게 담겼어요!",
                "송리단길 감성 골목 쇼윈도 앞에서 멋진 인증샷을 남겼네요.",
                "따뜻한 티타임과 달콤한 디저트가 여행의 피로를 녹여줘요.",
                "호수 야경이 반짝이는 창가에서 완벽한 하루를 마무리했어요."
            ]
        ),
        SampleTemplate(
            regionSlug: "ikseon-euljiro",
            regionName: "익선동·을지로",
            title: "익선동·을지로 뉴트로 골목 기행",
            transport: .walking,
            duration: .dayTrip,
            partySize: .duo,
            relationship: "연인 데이트",
            companions: ["정우", "유나"],
            totalDays: 1,
            totalDistanceKm: 3.9,
            aiComments: [
                "100년 한옥 처마 아래 뉴트로 감성이 완벽하게 살아났어요!",
                "대나무 정원과 스톤 드립 커피 조합이 분위기 끝판왕이에요.",
                "다시세운 옥상에서 내려다본 도심 지붕 파노라마가 장관이에요.",
                "힙지로 야장 감성으로 오늘의 미션을 유쾌하게 완주했어요!"
            ]
        )
    ]

    /// 가상 코스, 완료된 미션 기록, `LocalMissionMediaStorage`에 실제 저장된 더미 이미지 및
    /// 경량 샘플 리캡 MP4 파일 경로가 포함된 테스트 여행 1건을 SwiftData에 즉시 저장합니다.
    @discardableResult
    static func createSampleArchivedTrip(
        in modelContext: ModelContext,
        mediaStorage: (any MissionMediaStoring)? = nil,
        existingCount: Int = 0
    ) async throws -> ArchivedTrip {
        let storage = mediaStorage ?? LocalMissionMediaStorage.shared
        let template = templates[abs(existingCount) % templates.count]
        let roomId = UUID()
        let now = Date()
        let tripDate = Calendar.current.date(byAdding: .day, value: -(existingCount * 3), to: now) ?? now
        let startedAt = Calendar.current.date(byAdding: .hour, value: -6, to: tripDate) ?? tripDate

        let seedPlaces = RoutePlace.seoulSeedPlacesByRegion[template.regionSlug] ?? []
        let pickedCount = min(template.totalDays == 2 ? 5 : 4, seedPlaces.count)
        let selectedPlaces = Array(seedPlaces.prefix(pickedCount))

        let timeSlots: [(String, String, Int, SegmentTravelMode)] = [
            ("10:30", "11:30", 0, .none),
            ("11:45", "12:50", 12, .walk),
            ("13:10", "14:15", 15, .walk),
            ("14:35", "15:40", 14, .transit),
            ("16:00", "17:15", 10, .walk)
        ]

        var records: [ArchivedMissionRecord] = []
        var sampleSlideImages: [(placeName: String, image: UIImage)] = []
        var coverRelativePath: String?

        for (index, place) in selectedPlaces.enumerated() {
            let dayNumber = (template.totalDays > 1 && index >= 3) ? 2 : 1
            let stopOrder = (template.totalDays > 1 && index >= 3) ? (index - 2) : (index + 1)
            let slot = timeSlots[min(index, timeSlots.count - 1)]
            let missionId = UUID()
            let actorName = template.companions[index % max(1, template.companions.count)]
            let completedAt = Calendar.current.date(byAdding: .minute, value: 45 * (index + 1), to: startedAt) ?? tripDate
            let missionText = place.missionPrompts?.first ?? "\(place.name)에서 \(place.signature) 인증샷 남기기"
            let comment = template.aiComments[index % max(1, template.aiComments.count)]

            // 시뮬레이터용 감성 서울 엽서 이미지 렌더링 후 LocalMissionMediaStorage에 JPEG 파일로 저장
            let postcardImage = SampleRecapCardRenderer.renderPostcardImage(
                placeName: place.name,
                regionName: template.regionName,
                category: place.category,
                orderIndex: index + existingCount
            )
            sampleSlideImages.append((place.name, postcardImage))

            var savedStorageKey: String?
            var savedRelativePath: String?
            if let jpegData = postcardImage.jpegData(compressionQuality: 0.84) {
                let photoMeta = MissionPhotoRecord(
                    id: UUID(),
                    roomId: roomId,
                    missionId: missionId,
                    dayNumber: dayNumber,
                    stopOrder: stopOrder,
                    placeId: place.id,
                    placeName: place.name,
                    category: place.category,
                    missionContent: missionText,
                    aiComment: comment,
                    capturedBy: actorName,
                    capturedAt: completedAt,
                    storageKey: "",
                    remoteURLString: nil
                )
                if let saved = try? await storage.saveMissionPhoto(jpegData: jpegData, metadata: photoMeta) {
                    savedStorageKey = saved.storageKey
                    savedRelativePath = LocalMissionMediaStorage.relativePath(roomId: roomId, fileName: saved.storageKey)
                    if coverRelativePath == nil {
                        coverRelativePath = savedRelativePath
                    }
                }
            }

            let record = ArchivedMissionRecord(
                missionId: missionId,
                dayNumber: dayNumber,
                stopOrder: stopOrder,
                placeId: place.id,
                placeName: place.name,
                categoryRawValue: place.category.rawValue,
                arrivalTime: slot.0,
                departureTime: slot.1,
                travelMinutesFromPrevious: slot.2,
                travelModeRawValue: slot.3.rawValue,
                missionContent: missionText,
                isCompleted: true,
                completedBy: actorName,
                completedAt: completedAt,
                aiComment: comment,
                photoStorageKey: savedStorageKey,
                photoRelativePath: savedRelativePath,
                photoRemoteURLString: nil
            )
            records.append(record)
        }

        // 경량 샘플 MP4(540×960, 15fps) 생성 후 LocalMissionMediaStorage에 저장해 리캡 영상 재생/공유까지 즉시 검증 가능
        var recapVideoRelativePath: String?
        if let tempMP4 = try? await SampleQuickVideoRenderer.shared.renderSampleMP4(
            slides: sampleSlideImages,
            regionName: template.regionName
        ) {
            if let persistedURL = try? await storage.uploadRecapVideo(localFileURL: tempMP4, roomId: roomId),
               persistedURL.isFileURL {
                recapVideoRelativePath = LocalMissionMediaStorage.relativePath(fromLocalURL: persistedURL)
            }
            try? FileManager.default.removeItem(at: tempMP4)
        }

        let archivedTrip = ArchivedTrip(
            roomId: roomId,
            title: template.title,
            regionSlug: template.regionSlug,
            regionName: template.regionName,
            inviteCode: TravelRoom.generateInviteCode(),
            transportRawValue: template.transport.rawValue,
            durationRawValue: template.duration.rawValue,
            partySizeRawValue: template.partySize.rawValue,
            relationshipTitle: template.relationship,
            companionNames: template.companions,
            startedAt: startedAt,
            completedAt: tripDate,
            totalDays: template.totalDays,
            totalDistanceKm: template.totalDistanceKm,
            totalMissionCount: records.count,
            completedMissionCount: records.count,
            coverPhotoRelativePath: coverRelativePath,
            coverPhotoRemoteURLString: nil,
            recapVideoRelativePath: recapVideoRelativePath,
            recapVideoRemoteURLString: nil,
            recapTransitionRawValue: RecapTransitionStyle.kenBurns.rawValue,
            recapMusicRawValue: RecapMusicTrack.seochonAcoustic.rawValue,
            isDebugSample: true,
            missionRecords: records
        )

        for record in records {
            record.trip = archivedTrip
        }

        modelContext.insert(archivedTrip)
        try modelContext.save()
        return archivedTrip
    }
}

/// DEBUG 샘플 여행 생성 시 빠른 응답(<0.5초)으로 실제 재생·공유 가능한 경량 MP4를 만드는 전용 렌더러.
private actor SampleQuickVideoRenderer {
    static let shared = SampleQuickVideoRenderer()

    func renderSampleMP4(
        slides: [(placeName: String, image: UIImage)],
        regionName: String
    ) async throws -> URL {
        let cgImages = slides.compactMap { $0.image.cgImage }
        guard !cgImages.isEmpty else {
            throw RecapExportError.emptySlides
        }

        let width = 540
        let height = 960
        let fps: Int32 = 15
        let framesPerSlide = 15 // 슬라이드당 1초

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sample_recap_\(UUID().uuidString.lowercased()).mp4")
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try? FileManager.default.removeItem(at: outputURL)
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_800_000
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        guard writer.canAdd(input) else {
            throw RecapExportError.writerInitializationFailed
        }
        let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: nil)
        try writer.start()
        writer.startSession(atSourceTime: .zero)

        let totalFrames = cgImages.count * framesPerSlide
        let canvasRect = CGRect(x: 0, y: 0, width: width, height: height)

        for frameIdx in 0..<totalFrames {
            let slideIdx = min(cgImages.count - 1, frameIdx / framesPerSlide)
            let localProgress = CGFloat(frameIdx % framesPerSlide) / CGFloat(max(1, framesPerSlide - 1))

            guard let pixelBuffer = renderPixelBuffer(
                image: cgImages[slideIdx],
                canvasRect: canvasRect,
                zoomScale: 1.0 + localProgress * 0.05,
                caption: "\(regionName) · \(slides[slideIdx].placeName)"
            ) else {
                throw RecapExportError.pixelBufferCreationFailed
            }

            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: fps)
            try await receiver.append(CVReadOnlyPixelBuffer(unsafeBuffer: pixelBuffer), with: pts)
        }

        receiver.finish()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw RecapExportError.videoEncodingFailed(writer.error?.localizedDescription ?? "샘플 인코딩 실패")
        }
        return outputURL
    }

    private func renderPixelBuffer(
        image: CGImage,
        canvasRect: CGRect,
        zoomScale: CGFloat,
        caption: String
    ) -> CVPixelBuffer? {
        var bufferOut: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(canvasRect.width),
            Int(canvasRect.height),
            kCVPixelFormatType_32ARGB,
            attrs as CFDictionary,
            &bufferOut
        )
        guard status == kCVReturnSuccess, let buffer = bufferOut else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: base,
            width: Int(canvasRect.width),
            height: Int(canvasRect.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else {
            return nil
        }

        ctx.setFillColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
        ctx.fill(canvasRect)

        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        let fillScale = max(canvasRect.width / max(1, imgW), canvasRect.height / max(1, imgH)) * zoomScale
        let drawW = imgW * fillScale
        let drawH = imgH * fillScale
        let drawRect = CGRect(
            x: (canvasRect.width - drawW) / 2,
            y: (canvasRect.height - drawH) / 2,
            width: drawW,
            height: drawH
        )
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: drawRect)

        // 하단 캡션
        ctx.saveGState()
        ctx.translateBy(x: 0, y: canvasRect.height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        let attrsText: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 22, weight: .bold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.92)
        ]
        NSString(string: caption).draw(
            in: CGRect(x: 28, y: canvasRect.height - 84, width: canvasRect.width - 56, height: 34),
            withAttributes: attrsText
        )
        UIGraphicsPopContext()
        ctx.restoreGState()

        return buffer
    }
}
#endif

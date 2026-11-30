import Foundation
import UIKit

// MARK: - 미디어 스토리지 추상화 프로토콜 (로컬 프로토타입 ↔ Cloudflare R2 교체 가능)

/// 미션 인증 사진과 복기 리캡 영상을 저장·조회하는 스토리지 추상화 프로토콜.
/// 현재 프로토타입은 `LocalMissionMediaStorage`를 기본 구현으로 사용하며,
/// 추후 Cloudflare R2 연동 시 `CloudflareR2MediaStorage`를 주입해 뷰·뷰모델 수정 없이 전환할 수 있습니다.
protocol MissionMediaStoring: Sendable {
    var providerName: String { get }

    func saveMissionPhoto(jpegData: Data, metadata: MissionPhotoRecord) async throws -> MissionPhotoRecord
    func loadPhotoRecords(for roomId: UUID) async throws -> [MissionPhotoRecord]
    func loadPhotoData(for record: MissionPhotoRecord) async throws -> Data
    func deletePhoto(id: UUID, roomId: UUID) async throws
    func uploadRecapVideo(localFileURL: URL, roomId: UUID) async throws -> URL
}

nonisolated enum MissionMediaStorageError: LocalizedError, Sendable {
    case directoryUnavailable
    case fileNotFound
    case encodingFailed
    case remoteUploadUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .directoryUnavailable:
            "기기 내 추억 사진 저장 공간을 열지 못했어요. 저장 용량을 확인해 주세요."
        case .fileNotFound:
            "저장된 인증 사진 파일을 찾을 수 없어요."
        case .encodingFailed:
            "추억 사진 정보를 저장하는 중 문제가 발생했어요."
        case .remoteUploadUnavailable(let detail):
            "클라우드 미디어 업로드 설정이 아직 완료되지 않았어요. (\(detail))"
        }
    }
}

// MARK: - 로컬 파일 시스템 스토리지 구현 (iOS 로컬 프로토타입 기본값)

actor LocalMissionMediaStorage: MissionMediaStoring {
    static let shared = LocalMissionMediaStorage()

    nonisolated var providerName: String { "로컬 기기 저장소 (R2 전환 준비됨)" }

    private let rootFolderName = "TravelMissionMedia"
    private let manifestFileName = "manifest.json"

    func saveMissionPhoto(jpegData: Data, metadata: MissionPhotoRecord) async throws -> MissionPhotoRecord {
        let roomDir = try ensureRoomDirectory(roomId: metadata.roomId)
        let safeFileName = "\(metadata.id.uuidString.lowercased()).jpg"
        let fileURL = roomDir.appendingPathComponent(safeFileName)

        try jpegData.write(to: fileURL, options: [.atomic])

        let savedRecord = MissionPhotoRecord(
            id: metadata.id,
            roomId: metadata.roomId,
            missionId: metadata.missionId,
            dayNumber: metadata.dayNumber,
            stopOrder: metadata.stopOrder,
            placeId: metadata.placeId,
            placeName: metadata.placeName,
            category: metadata.category,
            missionContent: metadata.missionContent,
            aiComment: metadata.aiComment,
            capturedBy: metadata.capturedBy,
            capturedAt: metadata.capturedAt,
            storageKey: safeFileName,
            remoteURLString: metadata.remoteURLString
        )

        var records = try loadManifest(in: roomDir)
        records.removeAll { $0.id == savedRecord.id }
        records.append(savedRecord)
        records.sort { ($0.dayNumber, $0.stopOrder, $0.capturedAt) < ($1.dayNumber, $1.stopOrder, $1.capturedAt) }
        try writeManifest(records, in: roomDir)

        return savedRecord
    }

    func loadPhotoRecords(for roomId: UUID) async throws -> [MissionPhotoRecord] {
        let roomDir = try roomDirectoryURL(roomId: roomId)
        guard FileManager.default.fileExists(atPath: roomDir.path) else {
            return []
        }
        let records = try loadManifest(in: roomDir)
        // 실제 파일이 존재하는 레코드만 안전하게 반환
        return records.filter { record in
            let fileURL = roomDir.appendingPathComponent(record.storageKey)
            return FileManager.default.fileExists(atPath: fileURL.path)
        }
    }

    func loadPhotoData(for record: MissionPhotoRecord) async throws -> Data {
        let roomDir = try roomDirectoryURL(roomId: record.roomId)
        let fileURL = roomDir.appendingPathComponent(record.storageKey)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw MissionMediaStorageError.fileNotFound
        }
        return try Data(contentsOf: fileURL)
    }

    func deletePhoto(id: UUID, roomId: UUID) async throws {
        let roomDir = try roomDirectoryURL(roomId: roomId)
        guard FileManager.default.fileExists(atPath: roomDir.path) else { return }

        var records = try loadManifest(in: roomDir)
        if let target = records.first(where: { $0.id == id }) {
            let fileURL = roomDir.appendingPathComponent(target.storageKey)
            try? FileManager.default.removeItem(at: fileURL)
        }
        records.removeAll { $0.id == id }
        try writeManifest(records, in: roomDir)
    }

    func uploadRecapVideo(localFileURL: URL, roomId: UUID) async throws -> URL {
        let roomDir = try ensureRoomDirectory(roomId: roomId)
        let destination = roomDir.appendingPathComponent("recap_\(Int(Date().timeIntervalSince1970)).mp4")
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: localFileURL, to: destination)
        return destination
    }

    /// 주어진 `roomId`와 `storageKey`에 해당하는 Application Support 기준 상대 경로를 반환합니다.
    /// (iOS 샌드박스 컨테이너 경로가 재설치·업데이트 시 바뀌어도 복원 가능)
    nonisolated static func relativePath(roomId: UUID, fileName: String) -> String {
        "TravelMissionMedia/\(roomId.uuidString.lowercased())/\(fileName)"
    }

    /// 로컬 파일 URL이 Application Support 하위 경로라면 상대 경로 문자열로 변환합니다.
    nonisolated static func relativePath(fromLocalURL url: URL) -> String? {
        guard url.isFileURL,
              let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let basePath = appSupport.standardizedFileURL.path
        let targetPath = url.standardizedFileURL.path
        guard targetPath.hasPrefix(basePath) else { return nil }
        let suffix = String(targetPath.dropFirst(basePath.count))
        let trimmed = suffix.hasPrefix("/") ? String(suffix.dropFirst()) : suffix
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Application Support 기준 상대 경로를 현재 샌드박스의 실제 로컬 파일 URL로 복원합니다.
    nonisolated static func resolveLocalURL(relativePath: String) -> URL? {
        guard !relativePath.isEmpty,
              let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport.appendingPathComponent(relativePath)
    }

    /// 특정 방의 로컬 미디어 디렉터리 전체를 안전하게 정리합니다 (아카이브 삭제 시 사용).
    func deleteRoomMedia(roomId: UUID) async {
        guard let roomDir = try? roomDirectoryURL(roomId: roomId),
              FileManager.default.fileExists(atPath: roomDir.path) else {
            return
        }
        try? FileManager.default.removeItem(at: roomDir)
    }

    // MARK: - Private File Helpers

    private func roomDirectoryURL(roomId: UUID) throws -> URL {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw MissionMediaStorageError.directoryUnavailable
        }
        return appSupport
            .appendingPathComponent(rootFolderName, isDirectory: true)
            .appendingPathComponent(roomId.uuidString.lowercased(), isDirectory: true)
    }

    private func ensureRoomDirectory(roomId: UUID) throws -> URL {
        let url = try roomDirectoryURL(roomId: roomId)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private func loadManifest(in roomDir: URL) throws -> [MissionPhotoRecord] {
        let manifestURL = roomDir.appendingPathComponent(manifestFileName)
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            return []
        }
        let data = try Data(contentsOf: manifestURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([MissionPhotoRecord].self, from: data)) ?? []
    }

    private func writeManifest(_ records: [MissionPhotoRecord], in roomDir: URL) throws {
        let manifestURL = roomDir.appendingPathComponent(manifestFileName)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(records)
        try data.write(to: manifestURL, options: [.atomic])
    }
}

// MARK: - Cloudflare R2 연동용 어댑터 (Phase 2 Presigned URL 업로드 확장 포인트)

/// 향후 백엔드(`/api/media/presign`)와 Cloudflare R2를 연동할 때 바로 주입할 수 있는 스토리지 구현체.
/// 로컬 캐시(`LocalMissionMediaStorage`)를 유지하면서 R2 업로드 엔드포인트가 활성화되면 원격 동기화를 수행합니다.
struct CloudflareR2MediaStorage: MissionMediaStoring {
    let presignEndpointBaseURL: URL
    let bucketName: String
    let localCache: LocalMissionMediaStorage
    private let session: URLSession

    var providerName: String { "Cloudflare R2 (\(bucketName))" }

    init(
        presignEndpointBaseURL: URL,
        bucketName: String = "travel-mission-media",
        localCache: LocalMissionMediaStorage = .shared,
        session: URLSession = .shared
    ) {
        self.presignEndpointBaseURL = presignEndpointBaseURL
        self.bucketName = bucketName
        self.localCache = localCache
        self.session = session
    }

    func saveMissionPhoto(jpegData: Data, metadata: MissionPhotoRecord) async throws -> MissionPhotoRecord {
        // 1) 오프라인 복원력을 위해 로컬 캐시 우선 저장
        var saved = try await localCache.saveMissionPhoto(jpegData: jpegData, metadata: metadata)

        // 2) R2 Presigned URL 업로드 (백엔드 presign API 연결 시 자동 활성화)
        let objectKey = "rooms/\(metadata.roomId.uuidString.lowercased())/missions/\(metadata.id.uuidString.lowercased()).jpg"
        if let uploadedURL = try? await uploadToPresignedR2(
            data: jpegData,
            objectKey: objectKey,
            contentType: "image/jpeg"
        ) {
            saved.remoteURLString = uploadedURL.absoluteString
        }
        return saved
    }

    func loadPhotoRecords(for roomId: UUID) async throws -> [MissionPhotoRecord] {
        try await localCache.loadPhotoRecords(for: roomId)
    }

    func loadPhotoData(for record: MissionPhotoRecord) async throws -> Data {
        if let localData = try? await localCache.loadPhotoData(for: record) {
            return localData
        }
        if let remoteString = record.remoteURLString, let remoteURL = URL(string: remoteString) {
            let (data, _) = try await session.data(from: remoteURL)
            return data
        }
        throw MissionMediaStorageError.fileNotFound
    }

    func deletePhoto(id: UUID, roomId: UUID) async throws {
        try await localCache.deletePhoto(id: id, roomId: roomId)
    }

    func uploadRecapVideo(localFileURL: URL, roomId: UUID) async throws -> URL {
        let videoData = try Data(contentsOf: localFileURL)
        let objectKey = "rooms/\(roomId.uuidString.lowercased())/recaps/recap_\(Int(Date().timeIntervalSince1970)).mp4"
        if let remoteURL = try? await uploadToPresignedR2(
            data: videoData,
            objectKey: objectKey,
            contentType: "video/mp4"
        ) {
            return remoteURL
        }
        return try await localCache.uploadRecapVideo(localFileURL: localFileURL, roomId: roomId)
    }

    private func uploadToPresignedR2(data: Data, objectKey: String, contentType: String) async throws -> URL {
        let presignURL = presignEndpointBaseURL.appendingPathComponent("api/media/presign")
        var req = URLRequest(url: presignURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 8.0
        req.httpBody = try JSONEncoder().encode([
            "bucket": bucketName,
            "object_key": objectKey,
            "content_type": contentType
        ])

        let (respData, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MissionMediaStorageError.remoteUploadUnavailable("Presign API 미연결")
        }

        struct PresignPayload: Decodable {
            let upload_url: String
            let public_url: String
        }
        let decoded = try JSONDecoder().decode(PresignPayload.self, from: respData)
        guard let putURL = URL(string: decoded.upload_url), let publicURL = URL(string: decoded.public_url) else {
            throw MissionMediaStorageError.remoteUploadUnavailable("잘못된 Presigned URL")
        }

        var putReq = URLRequest(url: putURL)
        putReq.httpMethod = "PUT"
        putReq.setValue(contentType, forHTTPHeaderField: "Content-Type")
        putReq.timeoutInterval = 20.0
        let (_, putResp) = try await session.upload(for: putReq, from: data)
        guard let putHTTP = putResp as? HTTPURLResponse, (200...299).contains(putHTTP.statusCode) else {
            throw MissionMediaStorageError.remoteUploadUnavailable("R2 PUT 실패")
        }
        return publicURL
    }
}

// MARK: - 시뮬레이터/미리보기용 감성 서울 포스트카드 이미지 생성기

enum SampleRecapCardRenderer {
    /// 실제 촬영 사진이 아직 없는 경우에도 리캡 슬라이드쇼·MP4 내보내기를 즉시 체험할 수 있는
    /// 고해상도(768×1024) 서울 감성 엽서 이미지를 생성합니다.
    static func renderPostcardImage(
        placeName: String,
        regionName: String,
        category: PlaceCategory,
        orderIndex: Int
    ) -> UIImage {
        let size = CGSize(width: 768, height: 1024)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let palettes: [(UIColor, UIColor, UIColor)] = [
            (UIColor(red: 0.14, green: 0.24, blue: 0.42, alpha: 1), UIColor(red: 0.46, green: 0.35, blue: 0.54, alpha: 1), UIColor(red: 0.96, green: 0.67, blue: 0.46, alpha: 1)),
            (UIColor(red: 0.12, green: 0.34, blue: 0.32, alpha: 1), UIColor(red: 0.24, green: 0.52, blue: 0.46, alpha: 1), UIColor(red: 0.88, green: 0.80, blue: 0.58, alpha: 1)),
            (UIColor(red: 0.28, green: 0.18, blue: 0.30, alpha: 1), UIColor(red: 0.65, green: 0.34, blue: 0.40, alpha: 1), UIColor(red: 0.96, green: 0.72, blue: 0.56, alpha: 1)),
            (UIColor(red: 0.16, green: 0.22, blue: 0.34, alpha: 1), UIColor(red: 0.30, green: 0.44, blue: 0.64, alpha: 1), UIColor(red: 0.74, green: 0.84, blue: 0.94, alpha: 1)),
            (UIColor(red: 0.30, green: 0.22, blue: 0.18, alpha: 1), UIColor(red: 0.60, green: 0.42, blue: 0.30, alpha: 1), UIColor(red: 0.94, green: 0.82, blue: 0.64, alpha: 1))
        ]
        let palette = palettes[abs(orderIndex) % palettes.count]

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [palette.0.cgColor, palette.1.cgColor, palette.2.cgColor] as CFArray
            let space = CGColorSpaceCreateDeviceRGB()
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 0.55, 1.0]) {
                cg.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            // 부드러운 빛망울(보케) 장식
            cg.saveGState()
            UIColor.white.withAlphaComponent(0.12).setFill()
            cg.fillEllipse(in: CGRect(x: size.width * 0.58, y: 120, width: 260, height: 260))
            UIColor.white.withAlphaComponent(0.08).setFill()
            cg.fillEllipse(in: CGRect(x: -40, y: 420, width: 320, height: 320))
            cg.restoreGState()

            // 미니멀 필름 프레임 테두리
            let insetRect = CGRect(x: 42, y: 42, width: size.width - 84, height: size.height - 84)
            let borderPath = UIBezierPath(roundedRect: insetRect, cornerRadius: 28)
            UIColor.white.withAlphaComponent(0.24).setStroke()
            borderPath.lineWidth = 2
            borderPath.stroke()

            // 중앙 SF Symbol 아이콘
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 74, weight: .light)
            if let symbol = UIImage(systemName: category.iconName, withConfiguration: symbolConfig)?
                .withTintColor(UIColor.white.withAlphaComponent(0.92), renderingMode: .alwaysOriginal) {
                let symSize = symbol.size
                let symRect = CGRect(
                    x: (size.width - symSize.width) / 2,
                    y: size.height * 0.34 - symSize.height / 2,
                    width: symSize.width,
                    height: symSize.height
                )
                symbol.draw(in: symRect)
            }

            // 권역 태그 & 장소명 텍스트
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineSpacing = 6

            let tagAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 24, weight: .semibold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.84),
                .paragraphStyle: paragraph
            ]
            NSString(string: "SEOUL · \(regionName)").draw(
                in: CGRect(x: 64, y: size.height * 0.47, width: size.width - 128, height: 40),
                withAttributes: tagAttrs
            )

            let titleFont: UIFont = {
                if let serifDesc = UIFont.systemFont(ofSize: 52, weight: .bold).fontDescriptor.withDesign(.serif) {
                    return UIFont(descriptor: serifDesc, size: 52)
                }
                return UIFont.systemFont(ofSize: 52, weight: .bold)
            }()
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph
            ]
            NSString(string: placeName).draw(
                in: CGRect(x: 64, y: size.height * 0.53, width: size.width - 128, height: 140),
                withAttributes: titleAttrs
            )

            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 20, weight: .medium),
                .foregroundColor: UIColor.white.withAlphaComponent(0.75),
                .paragraphStyle: paragraph
            ]
            NSString(string: "SPOT #\(String(format: "%02d", orderIndex + 1)) · TRAVELMISSION").draw(
                in: CGRect(x: 64, y: size.height - 130, width: size.width - 128, height: 34),
                withAttributes: badgeAttrs
            )
        }
    }
}

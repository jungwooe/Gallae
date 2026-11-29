import Foundation

protocol MissionVerifying: Sendable {
    func verifyMission(payload: MissionVerifyRequestPayload) async throws -> MissionVerifyResponse
}

enum MissionVerificationAPIError: LocalizedError, Sendable {
    case invalidURL
    case serverError(statusCode: Int, message: String)
    case networkUnavailable
    case timedOut
    case invalidImageFormat(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "미션 인증 API 주소를 생성할 수 없습니다."
        case .serverError(let statusCode, let message):
            if message.isEmpty {
                "인증 서버 응답 오류 (HTTP \(statusCode))"
            } else {
                message
            }
        case .networkUnavailable:
            "백엔드 인증 서버에 연결할 수 없습니다. 네트워크 상태를 확인하고 다시 시도해 주세요."
        case .timedOut:
            "AI 사진 판별 응답이 지연되고 있어요. 잠시 후 다시 시도해 주세요."
        case .invalidImageFormat(let detail):
            detail.isEmpty
                ? "지원하지 않거나 손상된 이미지 형식이에요. 다른 사진을 선택해 주세요."
                : detail
        }
    }
}

// MARK: - FastAPI 백엔드 연동 서비스 (POST /api/missions/verify)

struct MissionVerificationAPIService: MissionVerifying {
    static let shared = MissionVerificationAPIService()

    private let baseURLString: String
    private let session: URLSession

    init(
        baseURLString: String? = nil,
        session: URLSession = .shared
    ) {
        let envBase = ProcessInfo.processInfo.environment["API_BASE_URL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = baseURLString
            ?? (envBase?.isEmpty == false ? envBase : nil)
            ?? "http://127.0.0.1:8000"
        self.baseURLString = resolved.hasSuffix("/") ? String(resolved.dropLast()) : resolved
        self.session = session
    }

    func verifyMission(payload: MissionVerifyRequestPayload) async throws -> MissionVerifyResponse {
        guard let url = URL(string: "\(baseURLString)/api/missions/verify") else {
            throw MissionVerificationAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 25.0
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where urlError.code == .timedOut {
            throw MissionVerificationAPIError.timedOut
        } catch {
            throw MissionVerificationAPIError.networkUnavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw MissionVerificationAPIError.serverError(statusCode: -1, message: "올바르지 않은 서버 응답입니다.")
        }

        guard (200...299).contains(http.statusCode) else {
            let detail = extractServerDetail(from: data)
            if http.statusCode == 504 {
                throw MissionVerificationAPIError.timedOut
            }
            if http.statusCode == 400 || http.statusCode == 413 || http.statusCode == 415 {
                throw MissionVerificationAPIError.invalidImageFormat(detail)
            }
            throw MissionVerificationAPIError.serverError(statusCode: http.statusCode, message: detail)
        }

        return try JSONDecoder().decode(MissionVerifyResponse.self, from: data)
    }

    private func extractServerDetail(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = json["detail"] as? String {
            return detail
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

// MARK: - Xcode Preview 전용 Mock 인증 서비스

struct PreviewMissionVerificationService: MissionVerifying {
    let shouldPass: Bool

    init(shouldPass: Bool = true) {
        self.shouldPass = shouldPass
    }

    func verifyMission(payload: MissionVerifyRequestPayload) async throws -> MissionVerifyResponse {
        try? await Task.sleep(for: .milliseconds(650))
        if shouldPass {
            return MissionVerifyResponse(
                passed: true,
                comment: "구도와 현장 분위기 모두 완벽해요! 오늘 여행의 베스트 컷이네요!",
                gpsVerified: true,
                distanceMeters: 24.5,
                allowedRadiusMeters: payload.isLargeVenue ? 250 : 150,
                verificationStage: .aiPassed,
                softLockApplied: false,
                failureCount: 0,
                remainingAttemptsUntilSoftLock: 2,
                aiProvider: "gemini-2.5-flash-lite"
            )
        } else {
            return MissionVerifyResponse(
                passed: false,
                comment: "조금만 더 장소나 음식 포인트가 잘 보이게 한 번 더 찍어볼까요?",
                gpsVerified: true,
                distanceMeters: 24.5,
                allowedRadiusMeters: payload.isLargeVenue ? 250 : 150,
                verificationStage: .aiFailed,
                softLockApplied: false,
                failureCount: 1,
                remainingAttemptsUntilSoftLock: 1,
                aiProvider: "gemini-2.5-flash-lite"
            )
        }
    }
}

import Foundation

protocol RegionFetching: Sendable {
    func fetchPilotRegions() async throws -> [PilotRegion]
}

enum RegionAPIError: LocalizedError, Sendable {
    case invalidURL
    case invalidResponse(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "올바르지 않은 API 주소입니다."
        case .invalidResponse(let statusCode):
            "서버 응답 오류가 발생했습니다. (HTTP \(statusCode))"
        }
    }
}

/// FastAPI 백엔드(`GET /api/v1/regions`)와 연동하는 서비스
struct RegionAPIService: RegionFetching {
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

    func fetchPilotRegions() async throws -> [PilotRegion] {
        guard let url = URL(string: "\(baseURLString)/api/v1/regions") else {
            throw RegionAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 3.0

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw RegionAPIError.invalidResponse(statusCode: -1)
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            throw RegionAPIError.invalidResponse(statusCode: httpResponse.statusCode)
        }

        let decoded = try JSONDecoder().decode(RegionListResponse.self, from: data)
        return decoded.regions
    }
}

/// Xcode Preview 및 오프라인 테스트용 Mock 서비스
struct PreviewRegionAPIService: RegionFetching {
    func fetchPilotRegions() async throws -> [PilotRegion] {
        PilotRegion.fallbackSeedRegions
    }
}

import Foundation

protocol RegionFetching: Sendable {
    func fetchPilotRegions() async throws -> [PilotRegion]
    func searchDestinations(
        query: String,
        transport: TransportMode,
        duration: TripDuration,
        partySize: PartySize,
        relationship: CompanionRelationship
    ) async throws -> RegionSearchResponse
    func fetchRandomCandidates(
        transport: TransportMode,
        duration: TripDuration,
        partySize: PartySize,
        relationship: CompanionRelationship,
        variationSeed: Int?,
        excludeSlugs: [String]
    ) async throws -> RandomDestinationCandidatesResponse
}

enum RegionAPIError: LocalizedError, Sendable {
    case invalidURL
    case invalidResponse(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "여행지 정보를 불러오는 주소가 올바르지 않아요."
        case .invalidResponse(let statusCode):
            statusCode >= 500
                ? "여행지 정보를 불러오는 중 일시적인 오류가 발생했어요."
                : "여행지 정보를 불러오지 못했어요. 잠시 후 다시 시도해 주세요."
        }
    }
}

/// FastAPI 백엔드(`/api/v1/regions`, `/search`, `/random-candidates`)와 연동하는 서비스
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
        guard let url = URL(string: "\(baseURLString)/api/v1/regions?include_expanded=true") else {
            throw RegionAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 3.0

        let (data, response) = try await session.data(for: request)
        try validate(response: response)

        let decoded = try JSONDecoder().decode(RegionListResponse.self, from: data)
        return decoded.regions
    }

    func searchDestinations(
        query: String,
        transport: TransportMode,
        duration: TripDuration,
        partySize: PartySize,
        relationship: CompanionRelationship
    ) async throws -> RegionSearchResponse {
        guard var components = URLComponents(string: "\(baseURLString)/api/v1/regions/search") else {
            throw RegionAPIError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "transport", value: transport.rawValue),
            URLQueryItem(name: "duration", value: duration.rawValue),
            URLQueryItem(name: "party_size", value: partySize.rawValue),
            URLQueryItem(name: "relationship", value: relationship.rawValue)
        ]
        guard let url = components.url else {
            throw RegionAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 3.0

        let (data, response) = try await session.data(for: request)
        try validate(response: response)

        return try JSONDecoder().decode(RegionSearchResponse.self, from: data)
    }

    func fetchRandomCandidates(
        transport: TransportMode,
        duration: TripDuration,
        partySize: PartySize,
        relationship: CompanionRelationship,
        variationSeed: Int? = nil,
        excludeSlugs: [String] = []
    ) async throws -> RandomDestinationCandidatesResponse {
        guard var components = URLComponents(string: "\(baseURLString)/api/v1/regions/random-candidates") else {
            throw RegionAPIError.invalidURL
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "transport", value: transport.rawValue),
            URLQueryItem(name: "duration", value: duration.rawValue),
            URLQueryItem(name: "party_size", value: partySize.rawValue),
            URLQueryItem(name: "relationship", value: relationship.rawValue),
            URLQueryItem(name: "count", value: "3")
        ]
        if let variationSeed {
            items.append(URLQueryItem(name: "variation_seed", value: String(variationSeed)))
        }
        if !excludeSlugs.isEmpty {
            items.append(URLQueryItem(name: "exclude_slugs", value: excludeSlugs.joined(separator: ",")))
        }
        components.queryItems = items

        guard let url = components.url else {
            throw RegionAPIError.invalidURL
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 3.5

        let (data, response) = try await session.data(for: request)
        try validate(response: response)

        return try JSONDecoder().decode(RandomDestinationCandidatesResponse.self, from: data)
    }

    private func validate(response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw RegionAPIError.invalidResponse(statusCode: -1)
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw RegionAPIError.invalidResponse(statusCode: httpResponse.statusCode)
        }
    }
}

// MARK: - 오프라인 로컬 검색·카드 폴백 엔진

enum LocalDestinationFallbackService {
    private static let regionAliases: [String: [String]] = [
        "seochon-buamdong": ["서촌", "부암동", "경복궁", "통인", "통인시장", "효자동", "체부동", "옥인동", "인왕산", "대림미술관"],
        "seongsu-seoulforest": ["성수", "성수동", "서울숲", "뚝섬", "연무장", "성동구", "성수카페"],
        "yeonnam-mangwon": ["연남", "연남동", "망원", "망원동", "망원시장", "홍대", "경의선숲길", "망리단길", "한강", "마포"],
        "jamsil-songridangil": ["잠실", "송리단길", "석촌호수", "석촌", "송파", "방이동", "롯데월드", "올림픽공원"],
        "ikseon-euljiro": ["익선동", "익선", "을지로", "힙지로", "종로3가", "세운상가", "인사동", "낙원동", "충무로"],
        "seoul-gangnam": ["서울강남", "강남", "강남구", "압구정", "신사", "가로수길", "코엑스", "청담"],
        "seoul-yongsan": ["서울용산", "용산", "용산구", "이태원", "한남동", "해방촌", "국립중앙박물관", "용리단길"],
        "gyeonggi-yongin": ["경기용인", "용인", "한국민속촌", "에버랜드", "보정동", "수지", "기흥"],
        "gyeonggi-goyang": ["경기고양", "고양", "일산", "일산호수공원", "행주산성", "킨텍스"],
        "gyeonggi-gapyeong": ["경기가평", "가평", "자라섬", "남이섬", "아침고요수목원", "청평"],
        "gyeonggi-suwon": ["경기수원", "수원", "수원화성", "화성행궁", "행궁동", "행리단길", "광교호수공원"],
        "gyeonggi-yangpyeong": ["경기양평", "양평", "두물머리", "세미원", "용문산", "양수리"],
        "gyeonggi-paju": ["경기파주", "파주", "헤이리", "출판도시", "임진각", "마장호수", "프로방스"]
    ]

    static func search(
        query: String,
        in regions: [PilotRegion] = PilotRegion.fallbackSeedRegions,
        transport: TransportMode,
        duration: TripDuration,
        relationship: CompanionRelationship
    ) -> RegionSearchResponse {
        let sourceRegions = regions.isEmpty ? PilotRegion.fallbackSeedRegions : regions
        let suggested = sourceRegions.map(\.name)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            return RegionSearchResponse(
                query: "",
                matchedCount: 0,
                matchedRegions: [],
                suggestedKeywords: suggested,
                message: "가고 싶은 동네나 여행지 이름을 입력해 보세요. 예: 성수, 서촌, 연남, 잠실, 을지로"
            )
        }

        let normalized = trimmed.lowercased().replacingOccurrences(of: "·", with: " ")
        let compact = normalized.replacingOccurrences(of: " ", with: "")
        let tokens = normalized.split(separator: " ").map(String.init)

        let matched = sourceRegions.compactMap { region -> (Int, PilotRegion)? in
            var score = 0
            let nameLower = region.name.lowercased()
            let nameCompact = nameLower.replacingOccurrences(of: "·", with: "").replacingOccurrences(of: " ", with: "")
            let aliases = regionAliases[region.slug] ?? []
            let districtsJoined = region.districts.joined(separator: " ").lowercased()
            let tagsJoined = region.tags.joined(separator: " ").lowercased()
            let seedPlaces = RoutePlace.seoulSeedPlacesByRegion[region.slug] ?? []

            if nameLower.contains(normalized) || nameCompact.contains(compact) {
                score += 100
            }
            if aliases.contains(where: { $0.contains(compact) || compact.contains($0) }) {
                score += 90
            }
            if region.slug.lowercased().contains(compact) || region.nameEn.lowercased().contains(normalized) {
                score += 80
            }
            if districtsJoined.contains(normalized) || tagsJoined.contains(normalized) {
                score += 65
            }
            if region.summary.lowercased().contains(normalized) || region.city.lowercased().contains(normalized) {
                score += 35
            }
            for token in tokens where token.count >= 2 {
                if nameCompact.contains(token) || aliases.contains(where: { $0.contains(token) }) {
                    score += 35
                }
            }
            if seedPlaces.contains(where: { $0.name.lowercased().contains(normalized) || $0.signature.lowercased().contains(normalized) }) {
                score += 50
            }

            return score > 0 ? (score, region) : nil
        }
        .sorted { $0.0 > $1.0 }
        .map {
            DestinationCardCandidate.fallbackCandidate(
                for: $0.1,
                transport: transport,
                duration: duration,
                relationship: relationship
            )
        }

        if matched.isEmpty {
            return RegionSearchResponse(
                query: trimmed,
                matchedCount: 0,
                matchedRegions: [],
                suggestedKeywords: suggested,
                message: "'\(trimmed)'와 바로 일치하는 큐레이션 여행지가 아직 없어요. 아래 추천 키워드를 선택하거나 다른 동네 이름으로 검색해 보세요."
            )
        }

        return RegionSearchResponse(
            query: trimmed,
            matchedCount: matched.count,
            matchedRegions: matched,
            suggestedKeywords: suggested,
            message: nil
        )
    }

    static func randomCandidates(
        from regions: [PilotRegion] = PilotRegion.fallbackSeedRegions,
        transport: TransportMode,
        duration: TripDuration,
        relationship: CompanionRelationship,
        excludeSlugs: [String]
    ) -> RandomDestinationCandidatesResponse {
        #if DEBUG
        if excludeSlugs.isEmpty && regions.count <= PilotRegion.fallbackSeedRegions.count {
            let cards = DestinationCardCandidate.debugMockCards.map { mock in
                DestinationCardCandidate.fallbackCandidate(
                    for: mock.region,
                    transport: transport,
                    duration: duration,
                    relationship: relationship
                )
            }
            return RandomDestinationCandidatesResponse(
                count: cards.count,
                variationSeed: Int.random(in: 1...999_999),
                dataSource: "debug_mock_fallback",
                candidates: cards
            )
        }
        #endif

        let cards = DestinationCardCandidate.fallbackDeck(
            from: regions,
            transport: transport,
            duration: duration,
            relationship: relationship,
            excluding: Set(excludeSlugs)
        )
        return RandomDestinationCandidatesResponse(
            count: cards.count,
            variationSeed: Int.random(in: 1...999_999),
            dataSource: "seed_fallback",
            candidates: cards
        )
    }
}

/// Xcode Preview 및 오프라인 테스트용 Mock 서비스
struct PreviewRegionAPIService: RegionFetching {
    func fetchPilotRegions() async throws -> [PilotRegion] {
        PilotRegion.fallbackSeedRegions
    }

    func searchDestinations(
        query: String,
        transport: TransportMode,
        duration: TripDuration,
        partySize: PartySize,
        relationship: CompanionRelationship
    ) async throws -> RegionSearchResponse {
        LocalDestinationFallbackService.search(
            query: query,
            transport: transport,
            duration: duration,
            relationship: relationship
        )
    }

    func fetchRandomCandidates(
        transport: TransportMode,
        duration: TripDuration,
        partySize: PartySize,
        relationship: CompanionRelationship,
        variationSeed: Int?,
        excludeSlugs: [String]
    ) async throws -> RandomDestinationCandidatesResponse {
        LocalDestinationFallbackService.randomCandidates(
            transport: transport,
            duration: duration,
            relationship: relationship,
            excludeSlugs: excludeSlugs
        )
    }
}

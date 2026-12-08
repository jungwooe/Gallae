import Foundation

protocol RoutePlanning: Sendable {
    func recommendRoute(
        for configuration: TravelSetupConfiguration,
        startTime: String,
        excludePlaceIDs: [String]
    ) async throws -> RoutePlan
    func swapPlace(
        in day: DayRoute,
        routeMeta: RoutePlan,
        targetIndex: Int,
        excludedPlaceIDs: [String]
    ) async throws -> RouteSwapResult
}

extension RoutePlanning {
    func recommendRoute(for configuration: TravelSetupConfiguration) async throws -> RoutePlan {
        try await recommendRoute(
            for: configuration,
            startTime: RouteStartTimePreset.defaultValue,
            excludePlaceIDs: []
        )
    }

    func recommendRoute(
        for configuration: TravelSetupConfiguration,
        excludePlaceIDs: [String]
    ) async throws -> RoutePlan {
        try await recommendRoute(
            for: configuration,
            startTime: RouteStartTimePreset.defaultValue,
            excludePlaceIDs: excludePlaceIDs
        )
    }

    func recommendRoute(
        for configuration: TravelSetupConfiguration,
        startTime: String
    ) async throws -> RoutePlan {
        try await recommendRoute(
            for: configuration,
            startTime: startTime,
            excludePlaceIDs: []
        )
    }
}

/// 매 코스 추천 호출 시 직전 값과 겹치지 않는 랜덤 `variation_seed` 정수를 생성합니다.
private actor VariationSeedGenerator {
    static let shared = VariationSeedGenerator()
    private var lastSeed: Int?

    func nextSeed() -> Int {
        var candidate = Int.random(in: 1...999_999)
        if let lastSeed, candidate == lastSeed {
            candidate = (candidate % 999_999) + 1
        }
        lastSeed = candidate
        return candidate
    }
}

enum RouteAPIError: LocalizedError, Sendable {
    case invalidURL
    case invalidResponse(statusCode: Int)
    case noAlternativeFound

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            "추천 동선 서비스 주소가 올바르지 않아요."
        case .invalidResponse(let statusCode):
            statusCode >= 500
                ? "추천 동선을 불러오는 중 일시적인 오류가 발생했어요."
                : "추천 동선을 불러오지 못했어요. 잠시 후 다시 시도해 주세요."
        case .noAlternativeFound:
            "이동수단 제약 조건을 만족하는 대체 장소를 찾지 못했습니다."
        }
    }
}

// MARK: - FastAPI 백엔드 연동 서비스 (/api/routes/recommend, /api/routes/swap)

struct RouteAPIService: RoutePlanning {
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

    func recommendRoute(
        for configuration: TravelSetupConfiguration,
        startTime: String = RouteStartTimePreset.defaultValue,
        excludePlaceIDs: [String] = []
    ) async throws -> RoutePlan {
        guard let url = URL(string: "\(baseURLString)/api/routes/recommend") else {
            throw RouteAPIError.invalidURL
        }

        let resolvedStartTime = RouteStartTimePreset.isValidStartTime(startTime)
            ? startTime.trimmingCharacters(in: .whitespacesAndNewlines)
            : RouteStartTimePreset.defaultValue

        let variationSeed = await VariationSeedGenerator.shared.nextSeed()
        let payload = RouteRecommendRequestPayload(
            regionSlug: configuration.region.slug,
            transport: configuration.transport.rawValue,
            duration: configuration.duration.rawValue,
            partySize: configuration.partySize.rawValue,
            relationship: configuration.relationship.rawValue,
            startTime: resolvedStartTime,
            variationSeed: variationSeed,
            excludePlaceIds: excludePlaceIDs
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 5.0
        request.httpBody = try JSONEncoder().encode(payload)

        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else {
                throw RouteAPIError.invalidResponse(statusCode: -1)
            }
            guard (200...299).contains(http.statusCode) else {
                throw RouteAPIError.invalidResponse(statusCode: http.statusCode)
            }
            return try JSONDecoder().decode(RoutePlan.self, from: data)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return LocalRouteFallbackPlanner.recommend(
                for: configuration,
                startTime: resolvedStartTime,
                variationSeed: variationSeed
            )
        }
    }

    func swapPlace(
        in day: DayRoute,
        routeMeta: RoutePlan,
        targetIndex: Int,
        excludedPlaceIDs: [String]
    ) async throws -> RouteSwapResult {
        guard let url = URL(string: "\(baseURLString)/api/routes/swap") else {
            throw RouteAPIError.invalidURL
        }

        let payload = SwapPayload(
            dayNumber: day.dayNumber,
            regionSlug: day.regionSlug,
            transport: routeMeta.transport.rawValue,
            duration: routeMeta.duration.rawValue,
            partySize: routeMeta.partySize.rawValue,
            relationship: routeMeta.relationship,
            currentPlaceIds: day.stops.map(\.place.id),
            targetIndex: targetIndex,
            excludedPlaceIds: excludedPlaceIDs,
            startTime: day.stops.first?.arrivalTime ?? "10:00"
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 4.0
        request.httpBody = try JSONEncoder().encode(payload)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw RouteAPIError.invalidResponse(statusCode: -1)
            }
            guard (200...299).contains(http.statusCode) else {
                throw RouteAPIError.invalidResponse(statusCode: http.statusCode)
            }
            return try JSONDecoder().decode(RouteSwapResult.self, from: data)
        } catch {
            do {
                return try LocalRouteFallbackPlanner.swap(
                    in: day,
                    transport: routeMeta.transport,
                    excludedPlaceIDs: excludedPlaceIDs,
                    targetIndex: targetIndex
                )
            } catch {
                #if DEBUG
                return try LocalRouteFallbackPlanner.debugOfflineSwap(
                    in: day,
                    transport: routeMeta.transport,
                    excludedPlaceIDs: excludedPlaceIDs,
                    targetIndex: targetIndex
                )
                #else
                throw error
                #endif
            }
        }
    }
}

nonisolated struct RouteRecommendRequestPayload: Encodable, Equatable, Sendable {
    let regionSlug: String
    let transport: String
    let duration: String
    let partySize: String
    let relationship: String
    let startTime: String
    let variationSeed: Int?
    let excludePlaceIds: [String]

    init(
        regionSlug: String,
        transport: String,
        duration: String,
        partySize: String,
        relationship: String,
        startTime: String = RouteStartTimePreset.defaultValue,
        variationSeed: Int? = nil,
        excludePlaceIds: [String] = []
    ) {
        self.regionSlug = regionSlug
        self.transport = transport
        self.duration = duration
        self.partySize = partySize
        self.relationship = relationship
        self.startTime = startTime
        self.variationSeed = variationSeed
        self.excludePlaceIds = excludePlaceIds
    }

    enum CodingKeys: String, CodingKey {
        case regionSlug = "region_slug"
        case transport
        case duration
        case partySize = "party_size"
        case relationship
        case startTime = "start_time"
        case variationSeed = "variation_seed"
        case excludePlaceIds = "exclude_place_ids"
    }
}

private nonisolated struct SwapPayload: Encodable, Sendable {
    let dayNumber: Int
    let regionSlug: String
    let transport: String
    let duration: String
    let partySize: String
    let relationship: String
    let currentPlaceIds: [String]
    let targetIndex: Int
    let excludedPlaceIds: [String]
    let startTime: String

    enum CodingKeys: String, CodingKey {
        case dayNumber = "day_number"
        case regionSlug = "region_slug"
        case transport
        case duration
        case partySize = "party_size"
        case relationship
        case currentPlaceIds = "current_place_ids"
        case targetIndex = "target_index"
        case excludedPlaceIds = "excluded_place_ids"
        case startTime = "start_time"
    }
}

// MARK: - Xcode Preview & 오프라인 로컬 폴백 플래너 (동일 이동수단 제약 준수)

struct PreviewRouteAPIService: RoutePlanning {
    func recommendRoute(
        for configuration: TravelSetupConfiguration,
        startTime: String = RouteStartTimePreset.defaultValue,
        excludePlaceIDs: [String] = []
    ) async throws -> RoutePlan {
        let variationSeed = await VariationSeedGenerator.shared.nextSeed()
        return LocalRouteFallbackPlanner.recommend(
            for: configuration,
            startTime: startTime,
            variationSeed: variationSeed
        )
    }

    func swapPlace(
        in day: DayRoute,
        routeMeta: RoutePlan,
        targetIndex: Int,
        excludedPlaceIDs: [String]
    ) async throws -> RouteSwapResult {
        try LocalRouteFallbackPlanner.swap(
            in: day,
            transport: routeMeta.transport,
            excludedPlaceIDs: excludedPlaceIDs,
            targetIndex: targetIndex
        )
    }
}

enum LocalRouteFallbackPlanner {
    private static let regionOrder = [
        "seochon-buamdong",
        "seongsu-seoulforest",
        "yeonnam-mangwon",
        "jamsil-songridangil",
        "ikseon-euljiro"
    ]

    private static let regionNames: [String: String] = [
        "seochon-buamdong": "서촌·부암동",
        "seongsu-seoulforest": "성수·서울숲",
        "yeonnam-mangwon": "연남·망원",
        "jamsil-songridangil": "잠실·송리단길",
        "ikseon-euljiro": "익선동·을지로"
    ]

    static func previewSampleRoute(
        transport: TransportMode = .publicTransit,
        duration: TripDuration = .twoNightsThreeDays,
        partySize: PartySize = .duo,
        relationship: CompanionRelationship = .coupleDate,
        startTime: String = RouteStartTimePreset.defaultValue
    ) -> RoutePlan {
        let config = TravelSetupConfiguration(
            transport: transport,
            duration: duration,
            partySize: partySize,
            relationship: relationship,
            regionSelectionMode: .manual,
            region: PilotRegion.fallbackSeedRegions[0]
        )
        return recommend(for: config, startTime: startTime)
    }

    static func recommend(
        for config: TravelSetupConfiguration,
        startTime: String = RouteStartTimePreset.defaultValue,
        variationSeed: Int? = nil
    ) -> RoutePlan {
        let dayCount = config.duration.daysCount
        let startIdx = regionOrder.firstIndex(of: config.region.slug) ?? 0
        let rotated = Array(regionOrder[startIdx...]) + Array(regionOrder[..<startIdx])
        let day1StartMinutes = RouteStartTimePreset.parseMinutes(startTime)

        var days: [DayRoute] = []
        for idx in 0..<dayCount {
            let slug = rotated[idx % rotated.count]
            let daySeed = variationSeed.map { $0 + idx * 13 }
            let dayStartMinutes = idx == 0 ? day1StartMinutes : (10 * 60)
            let orderedPlaces = selectOrderedPlaces(
                regionSlug: slug,
                transport: config.transport,
                relationship: config.relationship.rawValue,
                startMinutes: dayStartMinutes,
                variationSeed: daySeed
            )
            days.append(
                buildDayRoute(
                    dayNumber: idx + 1,
                    regionSlug: slug,
                    overrideRegionName: (idx == 0 && regionOrder.firstIndex(of: config.region.slug) == nil)
                        ? config.region.name
                        : nil,
                    orderedPlaces: orderedPlaces,
                    transport: config.transport,
                    startMinutes: dayStartMinutes,
                    solverStatus: "LOCAL_SEED_FALLBACK"
                )
            )
        }

        let totalDist = (days.reduce(0.0) { $0 + $1.totalDistanceKm } * 100).rounded() / 100
        let totalTravel = days.reduce(0) { $0 + $1.totalTravelMinutes }
        let totalStay = days.reduce(0) { $0 + $1.totalStayMinutes }
        let note: String? = dayCount > 1
            ? "\(dayCount)일 일정에 맞춰 서울 인기 권역을 겹치지 않게 구성했어요."
            : nil

        return RoutePlan(
            regionSlug: days[0].regionSlug,
            regionName: days[0].regionName,
            transport: config.transport,
            duration: config.duration,
            partySize: config.partySize,
            relationship: config.relationship.rawValue,
            totalDays: dayCount,
            totalDistanceKm: totalDist,
            totalTravelMinutes: totalTravel,
            totalStayMinutes: totalStay,
            solverStatus: "LOCAL_SEED_FALLBACK",
            note: note,
            days: days
        )
    }

    static func swap(
        in day: DayRoute,
        transport: TransportMode,
        excludedPlaceIDs: [String],
        targetIndex: Int
    ) throws -> RouteSwapResult {
        guard day.stops.indices.contains(targetIndex) else {
            throw RouteAPIError.noAlternativeFound
        }

        let currentPlaces = day.stops.map(\.place)
        let target = currentPlaces[targetIndex]
        let prev = targetIndex > 0 ? currentPlaces[targetIndex - 1] : nil
        let next = targetIndex < currentPlaces.count - 1 ? currentPlaces[targetIndex + 1] : nil

        let rawPool = RoutePlace.seoulSeedPlacesByRegion[day.regionSlug]
            ?? RoutePlace.seoulSeedPlacesByRegion["seochon-buamdong"]!
        let transportPool = filterByTransport(rawPool, transport: transport)

        let currentIDs = Set(currentPlaces.map(\.id))
        let excluded = Set(excludedPlaceIDs).union([target.id])

        func passesConstraints(_ candidate: RoutePlace) -> Bool {
            var trial = currentPlaces
            trial[targetIndex] = candidate
            if trial.count >= 2 && (targetIndex == 0 || targetIndex == 1) {
                if !isValidFirstPair(trial[0], trial[1]) { return false }
            }
            if transport == .walking {
                if targetIndex > 0 && !isWalkableLeg(trial[targetIndex - 1], candidate) { return false }
                if targetIndex < trial.count - 1 && !isWalkableLeg(candidate, trial[targetIndex + 1]) { return false }
            }
            if transport == .publicTransit {
                var hops = 0
                for idx in 1..<trial.count {
                    if segmentInfo(from: trial[idx - 1], to: trial[idx], transport: .publicTransit, legIndex: idx).mode == .transit {
                        hops += 1
                    }
                }
                if hops > 2 { return false }
            }
            return true
        }

        let validPool = transportPool.filter { !currentIDs.contains($0.id) && passesConstraints($0) }
        var pool = validPool.filter { !excluded.contains($0.id) && $0.category == target.category }
        if pool.isEmpty { pool = validPool.filter { $0.category == target.category } }
        if pool.isEmpty { pool = validPool.filter { !excluded.contains($0.id) } }
        if pool.isEmpty { pool = validPool }

        guard !pool.isEmpty else {
            throw RouteAPIError.noAlternativeFound
        }

        func detour(_ candidate: RoutePlace) -> Double {
            var oldDist = 0.0
            var newDist = 0.0
            if let prev {
                oldDist += distanceKm(from: prev, to: target)
                newDist += distanceKm(from: prev, to: candidate)
            }
            if let next {
                oldDist += distanceKm(from: target, to: next)
                newDist += distanceKm(from: candidate, to: next)
            }
            return ((newDist - oldDist) * 100).rounded() / 100
        }

        let ranked = pool.map { candidate -> SwapCandidateItem in
            let delta = detour(candidate)
            let reason = delta <= 0
                ? "기존 동선보다 \(String(format: "%.2f", abs(delta)))km 더 짧은 대체 장소"
                : "앞뒤 동선 변화 +\(String(format: "%.2f", delta))km 내 인접 대체 장소"
            return SwapCandidateItem(place: candidate, detourKm: delta, reason: reason)
        }
        .sorted { $0.detourKm < $1.detourKm }

        let replacement = ranked[0].place
        var updated = currentPlaces
        updated[targetIndex] = replacement

        let dayStartMinutes = RouteStartTimePreset.parseMinutes(
            day.stops.first?.arrivalTime ?? RouteStartTimePreset.defaultValue
        )
        let updatedDay = buildDayRoute(
            dayNumber: day.dayNumber,
            regionSlug: day.regionSlug,
            overrideRegionName: day.regionName,
            orderedPlaces: updated,
            transport: transport,
            startMinutes: dayStartMinutes,
            solverStatus: "LOCAL_SWAPPED"
        )

        return RouteSwapResult(
            dayNumber: day.dayNumber,
            replacedPlaceId: target.id,
            replacement: replacement,
            candidates: ranked,
            updatedDay: updatedDay
        )
    }

    #if DEBUG
    /// DEBUG 시뮬레이터 오프라인 테스트 전용: 백엔드 미실행 + 이동수단 제약으로 후보가 소진되었을 때도
    /// 동일 권역·동일 카테고리(우선) 미사용 장소로 안전하게 교체 결과를 생성합니다 (Release 빌드 자동 제외).
    static func debugOfflineSwap(
        in day: DayRoute,
        transport: TransportMode,
        excludedPlaceIDs: [String],
        targetIndex: Int
    ) throws -> RouteSwapResult {
        guard day.stops.indices.contains(targetIndex) else {
            throw RouteAPIError.noAlternativeFound
        }

        let currentPlaces = day.stops.map(\.place)
        let target = currentPlaces[targetIndex]
        let currentIDs = Set(currentPlaces.map(\.id))
        let excluded = Set(excludedPlaceIDs).union([target.id])

        let regionPool = RoutePlace.seoulSeedPlacesByRegion[day.regionSlug]
            ?? RoutePlace.seoulSeedPlacesByRegion["seochon-buamdong"]
            ?? []
        let unusedInDay = regionPool.filter { !currentIDs.contains($0.id) }

        var candidatesPool = unusedInDay.filter { !excluded.contains($0.id) && $0.category == target.category }
        if candidatesPool.isEmpty { candidatesPool = unusedInDay.filter { $0.category == target.category } }
        if candidatesPool.isEmpty { candidatesPool = unusedInDay.filter { !excluded.contains($0.id) } }
        if candidatesPool.isEmpty { candidatesPool = unusedInDay }

        guard !candidatesPool.isEmpty else {
            throw RouteAPIError.noAlternativeFound
        }

        let ranked = candidatesPool.map { candidate -> SwapCandidateItem in
            let dist = ((distanceKm(from: target, to: candidate)) * 100).rounded() / 100
            let reason = "같은 권역 추천 대체 장소 (기존 위치에서 \(String(format: "%.2f", dist))km)"
            return SwapCandidateItem(place: candidate, detourKm: dist, reason: reason)
        }
        .sorted { $0.detourKm < $1.detourKm }

        let replacement = ranked[0].place
        var updated = currentPlaces
        updated[targetIndex] = replacement

        let dayStartMinutes = RouteStartTimePreset.parseMinutes(
            day.stops.first?.arrivalTime ?? RouteStartTimePreset.defaultValue
        )
        let updatedDay = buildDayRoute(
            dayNumber: day.dayNumber,
            regionSlug: day.regionSlug,
            overrideRegionName: day.regionName,
            orderedPlaces: updated,
            transport: transport,
            startMinutes: dayStartMinutes,
            solverStatus: "DEBUG_OFFLINE_SWAPPED"
        )

        return RouteSwapResult(
            dayNumber: day.dayNumber,
            replacedPlaceId: target.id,
            replacement: replacement,
            candidates: ranked,
            updatedDay: updatedDay
        )
    }
    #endif

    // MARK: - 내부 제약 헬퍼

    private static func filterByTransport(_ places: [RoutePlace], transport: TransportMode) -> [RoutePlace] {
        guard transport == .car else { return places }
        return places.filter { ($0.parkingWalkMin ?? 99) <= 3 }
    }

    private static func isValidFirstPair(_ a: RoutePlace, _ b: RoutePlace) -> Bool {
        a.id != b.id && a.cluster == b.cluster && distanceKm(from: a, to: b) <= 0.35
    }

    private static func isWalkableLeg(_ a: RoutePlace, _ b: RoutePlace) -> Bool {
        let d = distanceKm(from: a, to: b)
        return d <= 1.40 && walkMinutes(distanceKm: d) <= 20
    }

    private static func selectOrderedPlaces(
        regionSlug: String,
        transport: TransportMode,
        relationship: String,
        startMinutes: Int = 10 * 60,
        variationSeed: Int? = nil
    ) -> [RoutePlace] {
        let rawPool = RoutePlace.seoulSeedPlacesByRegion[regionSlug]
            ?? RoutePlace.seoulSeedPlacesByRegion["seochon-buamdong"]!
        let pool = filterByTransport(rawPool, transport: transport)

        #if DEBUG
        if startMinutes >= 14 * 60 {
            return selectDebugLateStartPlaces(
                pool: pool,
                transport: transport,
                relationship: relationship,
                startMinutes: startMinutes,
                variationSeed: variationSeed
            )
        }
        #endif

        func score(_ p: RoutePlace) -> Double {
            let relScore = p.tags.contains(relationship) ? 3.0 : 0.0
            let openMin = parseHours(p.operatingHours).open
            let openBonus = openMin <= startMinutes ? 2.5 : -2.5
            return relScore + openBonus
        }

        let attractions = pool.filter { $0.category == .attraction }.sorted { score($0) > score($1) }
        let lunchRests = pool.filter { $0.category == .restaurant && ($0.mealSlot == "lunch" || $0.mealSlot == "both") }

        var validAnchors: [(Double, RoutePlace, RoutePlace)] = []
        for a in attractions {
            for r in lunchRests where isValidFirstPair(a, r) {
                validAnchors.append((score(a) + (r.mealSlot == "lunch" ? 1.0 : 0.0), a, r))
            }
        }
        if validAnchors.isEmpty {
            for a in pool {
                for b in pool where isValidFirstPair(a, b) {
                    validAnchors.append((score(a), a, b))
                }
            }
        }
        validAnchors.sort { $0.0 > $1.0 }

        let anchor: (RoutePlace, RoutePlace)?
        if !validAnchors.isEmpty {
            let topCount = min(validAnchors.count, 3)
            let anchorIdx = variationSeed.map { abs($0) % topCount } ?? 0
            anchor = (validAnchors[anchorIdx].1, validAnchors[anchorIdx].2)
        } else {
            anchor = nil
        }

        guard let (first, second) = anchor ?? (pool.count >= 2 ? (pool[0], pool[1]) : nil) else {
            return pool
        }

        var ordered: [RoutePlace] = [first, second]
        var usedIDs: Set<String> = [first.id, second.id]
        var transitHops = 0

        let targetCategories: [PlaceCategory] = [.cafe, .attraction, .attraction, .restaurant]
        for (stepIdx, category) in targetCategories.enumerated() {
            guard ordered.count < 6 else { break }
            let curr = ordered.last!
            let candidates = pool.filter { cand in
                guard !usedIDs.contains(cand.id) && cand.category == category else { return false }
                if category == .restaurant && cand.mealSlot == "lunch" { return false }
                if transport == .walking && !isWalkableLeg(curr, cand) { return false }
                if transport == .publicTransit {
                    let info = segmentInfo(from: curr, to: cand, transport: .publicTransit, legIndex: ordered.count)
                    if info.mode == .transit && transitHops >= 2 { return false }
                }
                return true
            }
            .sorted { distanceKm(from: curr, to: $0) < distanceKm(from: curr, to: $1) }

            guard !candidates.isEmpty else { continue }
            let topWindow = min(candidates.count, 2)
            let pickIdx = variationSeed.map { abs($0 + stepIdx) % topWindow } ?? 0
            let next = candidates[pickIdx]

            if transport == .publicTransit && segmentInfo(from: curr, to: next, transport: .publicTransit, legIndex: ordered.count).mode == .transit {
                transitHops += 1
            }
            ordered.append(next)
            usedIDs.insert(next.id)
        }

        return ordered
    }

    #if DEBUG
    /// DEBUG 시뮬레이터 오프라인 테스트용: 14:00 이후(점심 생략 오후·저녁) 및 17:00 이후(저녁·야간·카페) 코스 동적 구성
    private static func selectDebugLateStartPlaces(
        pool: [RoutePlace],
        transport: TransportMode,
        relationship: String,
        startMinutes: Int,
        variationSeed: Int?
    ) -> [RoutePlace] {
        let isEvening = startMinutes >= 17 * 60
        let targetLimit = isEvening ? 3 : 4

        let openPool = pool.filter { place in
            let (_, closeMin) = parseHours(place.operatingHours)
            return closeMin >= startMinutes + place.stayMinutes
        }
        let usable = openPool.count >= 2 ? openPool : pool

        func score(_ p: RoutePlace) -> Double {
            (p.tags.contains(relationship) ? 3.0 : 0.0)
        }

        let attractions = usable.filter { $0.category == .attraction }.sorted { score($0) > score($1) }
        let cafes = usable.filter { $0.category == .cafe }.sorted { score($0) > score($1) }
        let dinners = usable.filter {
            $0.category == .restaurant && ($0.mealSlot == "dinner" || $0.mealSlot == "both")
        }.sorted { score($0) > score($1) }

        var ordered: [RoutePlace] = []
        var usedIDs: Set<String> = []

        func appendIfValid(_ candidates: [RoutePlace], stepOffset: Int = 0) {
            let filtered = candidates.filter { cand in
                guard !usedIDs.contains(cand.id) else { return false }
                if let prev = ordered.last, transport == .walking && !isWalkableLeg(prev, cand) {
                    return false
                }
                return true
            }
            guard !filtered.isEmpty else { return }
            let window = min(filtered.count, 2)
            let pickIdx = variationSeed.map { abs($0 + stepOffset) % window } ?? 0
            let chosen = filtered[pickIdx]
            ordered.append(chosen)
            usedIDs.insert(chosen.id)
        }

        if isEvening {
            // 17:00 이후: 저녁 식사 → 카페 → 야간 개방 산책/명소 (가벼운 3곳 코스)
            appendIfValid(dinners, stepOffset: 0)
            appendIfValid(cafes, stepOffset: 1)
            let lateAttractions = attractions.filter {
                parseHours($0.operatingHours).close >= startMinutes + 150
            }
            appendIfValid(lateAttractions.isEmpty ? attractions : lateAttractions, stepOffset: 2)
        } else {
            // 14:00~16:59: 점심 생략 -> 오후 명소 → 카페 → 오후 명소 → 저녁 식사 (4곳 흐름)
            appendIfValid(attractions, stepOffset: 0)
            appendIfValid(cafes, stepOffset: 1)
            if ordered.count < targetLimit - 1 {
                appendIfValid(attractions, stepOffset: 2)
            }
            appendIfValid(dinners, stepOffset: 3)
        }

        if ordered.count < 2 {
            for place in usable where !usedIDs.contains(place.id) {
                ordered.append(place)
                usedIDs.insert(place.id)
                if ordered.count >= min(3, usable.count) { break }
            }
        }
        return Array(ordered.prefix(targetLimit))
    }
    #endif

    private static func buildDayRoute(
        dayNumber: Int,
        regionSlug: String,
        overrideRegionName: String? = nil,
        orderedPlaces: [RoutePlace],
        transport: TransportMode,
        startMinutes: Int = 10 * 60,
        solverStatus: String
    ) -> DayRoute {
        var stops: [RouteStopItem] = []
        var polyline: [RouteCoordinatePoint] = []
        var totalDist = 0.0
        var totalTravel = 0
        var totalStay = 0
        var transitHops = 0
        var clockMinutes = startMinutes
        let isAfternoonOrLater = startMinutes >= 14 * 60
        let isEvening = startMinutes >= 17 * 60

        for (idx, place) in orderedPlaces.enumerated() {
            var dist = 0.0
            var travel = 0
            var mode: SegmentTravelMode = .none

            if idx > 0 {
                let info = segmentInfo(from: orderedPlaces[idx - 1], to: place, transport: transport, legIndex: idx)
                dist = info.distanceKm
                travel = info.minutes
                mode = info.mode
                if mode == .transit { transitHops += 1 }
                clockMinutes += travel
            }

            if place.category == .restaurant {
                if isAfternoonOrLater {
                    clockMinutes = max(clockMinutes, isEvening ? startMinutes : (17 * 60 + 15))
                } else if idx <= orderedPlaces.count / 2 {
                    clockMinutes = max(clockMinutes, 11 * 60 + 45)
                } else {
                    clockMinutes = max(clockMinutes, 17 * 60 + 30)
                }
            }

            // 영업시간 시작 및 브레이크 타임 보정
            let (openMin, _) = parseHours(place.operatingHours)
            clockMinutes = max(clockMinutes, openMin)
            if let brk = parseBreakWindow(place.breakTime) {
                if clockMinutes < brk.end && (clockMinutes + place.stayMinutes) > brk.start {
                    clockMinutes = brk.end
                }
            }

            let arrival = formatClock(clockMinutes)
            let departure = formatClock(clockMinutes + place.stayMinutes)

            let slotLabel: String
            switch place.category {
            case .restaurant:
                slotLabel = (!isAfternoonOrLater && clockMinutes < 15 * 60) ? "점심 식사" : "저녁 식사"
            case .cafe:
                slotLabel = "카페 휴식"
            case .attraction:
                slotLabel = clockMinutes < 12 * 60 ? "오전 산책" : (clockMinutes < 16 * 60 ? "오후 탐방" : "노을·저녁 산책")
            }

            stops.append(
                RouteStopItem(
                    order: idx + 1,
                    place: place,
                    arrivalTime: arrival,
                    departureTime: departure,
                    travelMinutesFromPrev: travel,
                    distanceKmFromPrev: dist,
                    travelModeFromPrev: mode,
                    slotLabel: slotLabel
                )
            )
            polyline.append(RouteCoordinatePoint(lat: place.lat, lng: place.lng))

            totalDist += dist
            totalTravel += travel
            totalStay += place.stayMinutes
            clockMinutes += place.stayMinutes
        }

        let regionName = overrideRegionName ?? regionNames[regionSlug] ?? "서촌·부암동"
        return DayRoute(
            dayNumber: dayNumber,
            dayTitle: "\(dayNumber)일차 · \(regionName)",
            regionSlug: regionSlug,
            regionName: regionName,
            totalDistanceKm: (totalDist * 100).rounded() / 100,
            totalTravelMinutes: totalTravel,
            totalStayMinutes: totalStay,
            transitHopCount: transitHops,
            solverStatus: solverStatus,
            stops: stops,
            routePolyline: polyline
        )
    }

    private static func parseHours(_ raw: String?) -> (open: Int, close: Int) {
        guard let raw, raw.contains("-") else { return (0, 24 * 60) }
        let parts = raw.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return (0, 24 * 60) }
        let open = RouteStartTimePreset.parseMinutes(String(parts[0]))
        let closeRaw = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        let close = closeRaw == "24:00" ? 24 * 60 : RouteStartTimePreset.parseMinutes(closeRaw)
        return (open, close <= open ? 24 * 60 : close)
    }

    private static func parseBreakWindow(_ raw: String?) -> (start: Int, end: Int)? {
        guard let raw, raw.contains("-") else { return nil }
        let parts = raw.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let start = RouteStartTimePreset.parseMinutes(String(parts[0]))
        let end = RouteStartTimePreset.parseMinutes(String(parts[1]))
        return end > start ? (start, end) : nil
    }

    private static func segmentInfo(
        from a: RoutePlace,
        to b: RoutePlace,
        transport: TransportMode,
        legIndex: Int
    ) -> (distanceKm: Double, minutes: Int, mode: SegmentTravelMode) {
        let dist = distanceKm(from: a, to: b)
        let walkMin = walkMinutes(distanceKm: dist)

        if legIndex == 1 && a.cluster == b.cluster && dist <= 0.35 {
            return (dist, min(5, walkMin), .walk)
        }
        switch transport {
        case .walking:
            return (dist, walkMin, .walk)
        case .publicTransit:
            if dist < 0.70 {
                return (dist, walkMin, .walk)
            }
            return (dist, max(7, Int((dist / 14.0 * 60).rounded()) + 5), .transit)
        case .car:
            if a.cluster == b.cluster && dist <= 0.35 {
                return (dist, min(5, walkMin), .walk)
            }
            return (dist, max(5, Int((dist / 20.0 * 60).rounded()) + 4), .car)
        }
    }

    private static func distanceKm(from a: RoutePlace, to b: RoutePlace) -> Double {
        let r = 6371.0
        let phi1 = a.lat * .pi / 180
        let phi2 = b.lat * .pi / 180
        let dPhi = (b.lat - a.lat) * .pi / 180
        let dLambda = (b.lng - a.lng) * .pi / 180
        let h = sin(dPhi / 2) * sin(dPhi / 2)
            + cos(phi1) * cos(phi2) * sin(dLambda / 2) * sin(dLambda / 2)
        let km = 2 * r * atan2(sqrt(h), sqrt(1 - h)) * 1.20
        return (km * 100).rounded() / 100
    }

    private static func walkMinutes(distanceKm: Double) -> Int {
        guard distanceKm > 0.01 else { return 0 }
        return max(2, Int((distanceKm / 4.2 * 60).rounded()))
    }

    private static func formatClock(_ minutes: Int) -> String {
        let clamped = minutes % (24 * 60)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }
}

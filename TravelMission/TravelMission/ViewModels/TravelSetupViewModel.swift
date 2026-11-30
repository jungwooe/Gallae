import Foundation
import Observation

enum RegionDataSourceState: Equatable {
    case idle
    case loading
    case liveAPI
    case fallbackSeed
}

@Observable
final class TravelSetupViewModel {
    // MARK: - 사용자 선택 상태
    var selectedTransport: TransportMode?
    var selectedDuration: TripDuration?
    var selectedPartySize: PartySize? {
        didSet {
            guard oldValue != selectedPartySize else { return }
            if let relationship = selectedRelationship,
               let partySize = selectedPartySize,
               !partySize.availableRelationships.contains(relationship) {
                selectedRelationship = nil
            } else if selectedPartySize == nil {
                selectedRelationship = nil
            }
        }
    }
    var selectedRelationship: CompanionRelationship?
    var regionSelectionMode: RegionSelectionMode = .random
    var selectedRegion: PilotRegion?

    // MARK: - 권역 목록 및 연동 상태
    private(set) var regions: [PilotRegion] = PilotRegion.fallbackSeedRegions
    private(set) var dataSourceState: RegionDataSourceState = .idle
    private(set) var randomRollCount: Int = 0
    private(set) var isRecommendingRoute: Bool = false
    private(set) var isResumingActiveRoom: Bool = false
    var resumeRoomErrorMessage: String?

    // MARK: - 다음 화면(AI 추천 동선 / 동행자 미션 보드) 네비게이션 상태
    var recommendedRoute: RoutePlan?
    var joinedRoomSession: RoomSession?

    private let regionService: any RegionFetching
    let routeService: any RoutePlanning
    let roomService: any RoomServicing
    let activeRoomStore: ActiveRoomStore

    init(
        regionService: any RegionFetching = RegionAPIService(),
        routeService: any RoutePlanning = RouteAPIService(),
        roomService: any RoomServicing = CompanionRoomService.shared,
        activeRoomStore: ActiveRoomStore = .shared
    ) {
        self.regionService = regionService
        self.routeService = routeService
        self.roomService = roomService
        self.activeRoomStore = activeRoomStore
    }

    var activeRoom: ActiveRoomRecord? {
        activeRoomStore.activeRoom
    }

    // MARK: - 파생 상태

    var availableRelationships: [CompanionRelationship] {
        selectedPartySize?.availableRelationships ?? []
    }

    var isTransportCompleted: Bool { selectedTransport != nil }
    var isDurationCompleted: Bool { selectedDuration != nil }
    var isPartyCompleted: Bool { selectedPartySize != nil && selectedRelationship != nil }
    var isRegionCompleted: Bool { selectedRegion != nil }

    var completedStepCount: Int {
        [isTransportCompleted, isDurationCompleted, isPartyCompleted, isRegionCompleted]
            .filter { $0 }
            .count
    }

    var totalStepCount: Int { 4 }

    var isReadyToStart: Bool {
        completedStepCount == totalStepCount
    }

    var selectionSummaryText: String? {
        var parts: [String] = []
        if let selectedTransport { parts.append(selectedTransport.title) }
        if let selectedDuration { parts.append(selectedDuration.title) }
        if let selectedPartySize, let selectedRelationship {
            parts.append("\(selectedPartySize.title) · \(selectedRelationship.title)")
        } else if let selectedPartySize {
            parts.append(selectedPartySize.title)
        }
        if let selectedRegion { parts.append(selectedRegion.name) }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    // MARK: - 액션

    func loadRegionsIfNeeded() async {
        guard dataSourceState == .idle else { return }
        await refreshRegions()
    }

    func refreshRegions() async {
        dataSourceState = .loading
        do {
            let fetched = try await regionService.fetchPilotRegions()
            if !fetched.isEmpty {
                regions = fetched
                dataSourceState = .liveAPI
            } else {
                regions = PilotRegion.fallbackSeedRegions
                dataSourceState = .fallbackSeed
            }
        } catch {
            regions = PilotRegion.fallbackSeedRegions
            dataSourceState = .fallbackSeed
        }
    }

    func pickRandomRegion() {
        guard !regions.isEmpty else { return }
        let candidates = regions.filter { $0.id != selectedRegion?.id }
        selectedRegion = (candidates.isEmpty ? regions : candidates).randomElement()
        randomRollCount += 1
    }

    func selectRegionMode(_ mode: RegionSelectionMode) {
        regionSelectionMode = mode
    }

    func requestRecommendedRoute() async {
        guard
            !isRecommendingRoute,
            let transport = selectedTransport,
            let duration = selectedDuration,
            let partySize = selectedPartySize,
            let relationship = selectedRelationship,
            let region = selectedRegion
        else { return }

        let configuration = TravelSetupConfiguration(
            transport: transport,
            duration: duration,
            partySize: partySize,
            relationship: relationship,
            regionSelectionMode: regionSelectionMode,
            region: region
        )

        isRecommendingRoute = true
        defer { isRecommendingRoute = false }

        do {
            let route = try await routeService.recommendRoute(for: configuration)
            recommendedRoute = route
        } catch {
            recommendedRoute = LocalRouteFallbackPlanner.recommend(
                for: configuration,
                variationSeed: Int.random(in: 1...999_999)
            )
        }
    }

    func resumeActiveRoom() async {
        guard !isResumingActiveRoom, let record = activeRoomStore.activeRoom else { return }
        isResumingActiveRoom = true
        defer { isResumingActiveRoom = false }

        let cached = activeRoomStore.cachedSessionSnapshot(for: record.roomId)
        do {
            let session = try await roomService.resumeRoom(record: record, cachedSession: cached)
            activeRoomStore.save(session: session)
            joinedRoomSession = session
        } catch {
            let mapped = AppErrorMapper.map(error, context: "진행 중인 여행 복원")
            resumeRoomErrorMessage = mapped.message
        }
    }

    func clearActiveRoom() {
        activeRoomStore.clear()
    }

    func resetAll() {
        selectedTransport = nil
        selectedDuration = nil
        selectedPartySize = nil
        selectedRelationship = nil
        regionSelectionMode = .random
        selectedRegion = nil
        recommendedRoute = nil
    }
}

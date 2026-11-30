import Foundation
import Observation

enum RegionDataSourceState: Equatable {
    case idle
    case loading
    case liveAPI
    case fallbackSeed
}

struct SelectedWizardChip: Identifiable, Equatable, Sendable {
    let step: TravelSetupStep
    let label: String
    let iconName: String

    var id: TravelSetupStep { step }
}

@Observable
final class TravelSetupViewModel {
    // MARK: - 1화면 1선택 위저드 네비게이션 상태
    var currentStep: TravelSetupStep = .transport
    var isNavigatingForward: Bool = true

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

    // MARK: - 목적지 직접 입력(검색/매칭) 상태
    var destinationQuery: String = ""
    private(set) var searchMatchedCards: [DestinationCardCandidate] = []
    private(set) var suggestedKeywords: [String] = PilotRegion.fallbackSeedRegions.map(\.name)
    private(set) var searchGuidanceMessage: String?
    private(set) var isSearchingDestination: Bool = false

    // MARK: - 랜덤 추천 3D 카드 덱 상태
    private(set) var randomCandidates: [DestinationCardCandidate] = []
    private(set) var isLoadingRandomCandidates: Bool = false
    private(set) var randomCandidatesDataSource: String = "seed_fallback"
    private(set) var randomRollCount: Int = 0

    // MARK: - 권역 목록 및 연동 상태
    private(set) var regions: [PilotRegion] = PilotRegion.fallbackSeedRegions
    private(set) var dataSourceState: RegionDataSourceState = .idle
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

        #if DEBUG
        self.randomCandidates = DestinationCardCandidate.debugMockCards
        self.randomCandidatesDataSource = "debug_mock_fallback"
        #else
        self.randomCandidates = DestinationCardCandidate.fallbackDeck()
        #endif
    }

    var activeRoom: ActiveRoomRecord? {
        activeRoomStore.activeRoom
    }

    // MARK: - 파생 상태

    var availableRelationships: [CompanionRelationship] {
        selectedPartySize?.availableRelationships ?? []
    }

    var effectiveTransport: TransportMode {
        selectedTransport ?? .publicTransit
    }

    var effectiveDuration: TripDuration {
        selectedDuration ?? .dayTrip
    }

    var effectivePartySize: PartySize {
        selectedPartySize ?? .duo
    }

    var effectiveRelationship: CompanionRelationship {
        selectedRelationship ?? effectivePartySize.availableRelationships.first ?? .coupleDate
    }

    var isTransportCompleted: Bool { selectedTransport != nil }
    var isDurationCompleted: Bool { selectedDuration != nil }
    var isPartySizeCompleted: Bool { selectedPartySize != nil }
    var isRelationshipCompleted: Bool { selectedRelationship != nil }
    var isPartyCompleted: Bool { isPartySizeCompleted && isRelationshipCompleted }
    var isRegionCompleted: Bool { selectedRegion != nil }

    var completedStepCount: Int {
        [
            isTransportCompleted,
            isDurationCompleted,
            isPartySizeCompleted,
            isRelationshipCompleted,
            isRegionCompleted
        ]
        .filter { $0 }
        .count
    }

    var totalStepCount: Int { TravelSetupStep.totalCount }

    var canGoBack: Bool { currentStep.previous != nil }

    var hasSelectionForCurrentStep: Bool {
        switch currentStep {
        case .transport: isTransportCompleted
        case .duration: isDurationCompleted
        case .partySize: isPartySizeCompleted
        case .relationship: isRelationshipCompleted
        case .destination: isRegionCompleted
        }
    }

    var previousStepChips: [SelectedWizardChip] {
        var chips: [SelectedWizardChip] = []
        if currentStep.rawValue > TravelSetupStep.transport.rawValue, let selectedTransport {
            chips.append(SelectedWizardChip(step: .transport, label: selectedTransport.title, iconName: selectedTransport.iconName))
        }
        if currentStep.rawValue > TravelSetupStep.duration.rawValue, let selectedDuration {
            chips.append(SelectedWizardChip(step: .duration, label: selectedDuration.title, iconName: "calendar"))
        }
        if currentStep.rawValue > TravelSetupStep.partySize.rawValue, let selectedPartySize {
            chips.append(SelectedWizardChip(step: .partySize, label: selectedPartySize.title, iconName: selectedPartySize.iconName))
        }
        if currentStep.rawValue > TravelSetupStep.relationship.rawValue, let selectedRelationship {
            chips.append(SelectedWizardChip(step: .relationship, label: selectedRelationship.title, iconName: selectedRelationship.iconName))
        }
        return chips
    }

    var isReadyToStart: Bool {
        completedStepCount == totalStepCount
    }

    func moveToStep(_ step: TravelSetupStep) {
        guard step != currentStep else { return }
        isNavigatingForward = step.rawValue >= currentStep.rawValue
        currentStep = step
    }

    func goToPreviousStep() {
        guard let prev = currentStep.previous else { return }
        isNavigatingForward = false
        currentStep = prev
    }

    func goToNextStep() {
        guard let next = currentStep.next else { return }
        isNavigatingForward = true
        currentStep = next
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

    // MARK: - 권역 및 랜덤 3장 카드 로딩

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
                suggestedKeywords = fetched.map(\.name)
                dataSourceState = .liveAPI
            } else {
                regions = PilotRegion.fallbackSeedRegions
                suggestedKeywords = regions.map(\.name)
                dataSourceState = .fallbackSeed
            }
        } catch {
            regions = PilotRegion.fallbackSeedRegions
            suggestedKeywords = regions.map(\.name)
            dataSourceState = .fallbackSeed
        }

        await loadRandomCandidates(excludeCurrent: false)
    }

    func loadRandomCandidates(excludeCurrent: Bool = true) async {
        isLoadingRandomCandidates = true
        defer { isLoadingRandomCandidates = false }

        let excludedSlugs = excludeCurrent ? randomCandidates.map(\.region.slug) : []
        let seed = Int.random(in: 1...999_999)

        do {
            let response = try await regionService.fetchRandomCandidates(
                transport: effectiveTransport,
                duration: effectiveDuration,
                partySize: effectivePartySize,
                relationship: effectiveRelationship,
                variationSeed: seed,
                excludeSlugs: excludedSlugs
            )
            if !response.candidates.isEmpty {
                randomCandidates = response.candidates
                randomCandidatesDataSource = response.dataSource
                if excludeCurrent {
                    randomRollCount += 1
                }
                return
            }
        } catch {
            // 로컬 서버 미실행·지연 시 #if DEBUG 목업 또는 로컬 시드 3장으로 안전 폴백
        }

        let fallback = LocalDestinationFallbackService.randomCandidates(
            from: regions,
            transport: effectiveTransport,
            duration: effectiveDuration,
            relationship: effectiveRelationship,
            excludeSlugs: excludedSlugs
        )
        randomCandidates = fallback.candidates
        randomCandidatesDataSource = fallback.dataSource
        if excludeCurrent {
            randomRollCount += 1
        }
    }

    // MARK: - 목적지 직접 입력(검색/매칭)

    func performDestinationSearch(autoSelectIfSingle: Bool = false) async {
        let trimmed = destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchMatchedCards = []
            searchGuidanceMessage = nil
            return
        }

        isSearchingDestination = true
        defer { isSearchingDestination = false }

        let response: RegionSearchResponse
        do {
            response = try await regionService.searchDestinations(
                query: trimmed,
                transport: effectiveTransport,
                duration: effectiveDuration,
                partySize: effectivePartySize,
                relationship: effectiveRelationship
            )
        } catch {
            response = LocalDestinationFallbackService.search(
                query: trimmed,
                in: regions,
                transport: effectiveTransport,
                duration: effectiveDuration,
                relationship: effectiveRelationship
            )
        }

        // 비동기 응답 도중 입력값이 바뀐 경우 구 응답 무시
        guard destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else {
            return
        }

        searchMatchedCards = response.matchedRegions
        if !response.suggestedKeywords.isEmpty {
            suggestedKeywords = response.suggestedKeywords
        }
        searchGuidanceMessage = response.message

        if autoSelectIfSingle, let first = response.matchedRegions.first {
            selectedRegion = first.region
        }
    }

    func selectQuickKeyword(_ keyword: String) async {
        destinationQuery = keyword
        await performDestinationSearch(autoSelectIfSingle: true)
    }

    func selectMatchedCandidate(_ candidate: DestinationCardCandidate) {
        selectedRegion = candidate.region
        destinationQuery = candidate.region.name
        searchGuidanceMessage = nil
    }

    func clearDestinationQuery() {
        destinationQuery = ""
        searchMatchedCards = []
        searchGuidanceMessage = nil
        if regionSelectionMode == .manual {
            selectedRegion = nil
        }
    }

    func selectRegionMode(_ mode: RegionSelectionMode) {
        regionSelectionMode = mode
    }

    // MARK: - 3D 카드 뒷면에서 바로 코스 생성

    func createCourseFromCard(_ candidate: DestinationCardCandidate) async {
        // 상단 조건 중 미선택 항목이 있다면 기본값을 자연스럽게 채워 즉시 코스를 생성
        if selectedTransport == nil { selectedTransport = .publicTransit }
        if selectedDuration == nil { selectedDuration = .dayTrip }
        if selectedPartySize == nil { selectedPartySize = .duo }
        if selectedRelationship == nil { selectedRelationship = effectiveRelationship }
        regionSelectionMode = .random
        selectedRegion = candidate.region

        await requestRecommendedRoute()
    }

    // MARK: - 동선 추천 및 방 복원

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
        isNavigatingForward = false
        currentStep = .transport
        selectedTransport = nil
        selectedDuration = nil
        selectedPartySize = nil
        selectedRelationship = nil
        regionSelectionMode = .random
        selectedRegion = nil
        destinationQuery = ""
        searchMatchedCards = []
        searchGuidanceMessage = nil
        recommendedRoute = nil
    }
}

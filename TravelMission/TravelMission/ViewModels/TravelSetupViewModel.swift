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
    private(set) var submissionCount: Int = 0

    // MARK: - 완료 시트 상태
    var completedConfiguration: TravelSetupConfiguration?

    private let regionService: any RegionFetching

    init(regionService: any RegionFetching = RegionAPIService()) {
        self.regionService = regionService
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

    func submitSetup() {
        guard
            let transport = selectedTransport,
            let duration = selectedDuration,
            let partySize = selectedPartySize,
            let relationship = selectedRelationship,
            let region = selectedRegion
        else { return }

        submissionCount += 1
        completedConfiguration = TravelSetupConfiguration(
            transport: transport,
            duration: duration,
            partySize: partySize,
            relationship: relationship,
            regionSelectionMode: regionSelectionMode,
            region: region
        )
    }

    func resetAll() {
        selectedTransport = nil
        selectedDuration = nil
        selectedPartySize = nil
        selectedRelationship = nil
        regionSelectionMode = .random
        selectedRegion = nil
        completedConfiguration = nil
    }
}

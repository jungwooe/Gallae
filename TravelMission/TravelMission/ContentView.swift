//
//  ContentView.swift
//  TravelMission
//
//  Created by 정우 on 11/29/26.
//

import SwiftData
import SwiftUI

private enum TravelAppTab: Hashable {
    case explore
    case archive
}

struct ContentView: View {
    private let regionService: any RegionFetching
    private let routeService: any RoutePlanning
    private let roomService: any RoomServicing

    @State private var selectedTab: TravelAppTab = .explore
    @State private var pendingInviteCode: String?

    init(
        regionService: any RegionFetching = RegionAPIService(),
        routeService: any RoutePlanning = RouteAPIService(),
        roomService: any RoomServicing = CompanionRoomService.shared
    ) {
        self.regionService = regionService
        self.routeService = routeService
        self.roomService = roomService
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("여행 시작", systemImage: "map.fill", value: TravelAppTab.explore) {
                NavigationStack {
                    TravelSetupView(
                        viewModel: TravelSetupViewModel(
                            regionService: regionService,
                            routeService: routeService,
                            roomService: roomService
                        ),
                        pendingInviteCode: $pendingInviteCode
                    )
                }
            }

            Tab("내 기록함", systemImage: "book.pages.fill", value: TravelAppTab.archive) {
                NavigationStack {
                    TripArchiveListView(
                        onStartNewTrip: {
                            selectedTab = .explore
                        }
                    )
                }
            }
        }
        .onOpenURL { url in
            if let code = TravelRoom.extractInviteCode(from: url) {
                selectedTab = .explore
                pendingInviteCode = code
            }
        }
    }
}

#Preview {
    ContentView(
        regionService: PreviewRegionAPIService(),
        routeService: PreviewRouteAPIService(),
        roomService: PreviewRoomService()
    )
    .modelContainer(for: [ArchivedTrip.self, ArchivedMissionRecord.self], inMemory: true)
}

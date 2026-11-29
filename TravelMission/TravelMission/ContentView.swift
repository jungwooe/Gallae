//
//  ContentView.swift
//  TravelMission
//
//  Created by 정우 on 11/29/26.
//

import SwiftUI

struct ContentView: View {
    private let regionService: any RegionFetching
    private let routeService: any RoutePlanning
    private let roomService: any RoomServicing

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
        .onOpenURL { url in
            if let code = TravelRoom.extractInviteCode(from: url) {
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
}

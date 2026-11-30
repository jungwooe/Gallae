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

    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    @State private var selectedTab: TravelAppTab = .explore
    @State private var pendingInviteCode: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        Group {
            if hasCompletedOnboarding {
                mainTabView
                    .transition(.opacity)
            } else {
                OnboardingView {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.45, dampingFraction: 0.82)) {
                        hasCompletedOnboarding = true
                    }
                }
                .transition(.opacity)
            }
        }
        .onOpenURL { url in
            if let code = TravelRoom.extractInviteCode(from: url) {
                hasCompletedOnboarding = true
                selectedTab = .explore
                pendingInviteCode = code
            }
        }
    }

    private var mainTabView: some View {
        TabView(selection: $selectedTab) {
            Tab("여행 시작", systemImage: "map.fill", value: TravelAppTab.explore) {
                NavigationStack {
                    TravelSetupView(
                        viewModel: TravelSetupViewModel(
                            regionService: regionService,
                            routeService: routeService,
                            roomService: roomService
                        ),
                        pendingInviteCode: $pendingInviteCode,
                        onReplayOnboarding: {
                            withAnimation(reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.80)) {
                                hasCompletedOnboarding = false
                            }
                        }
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

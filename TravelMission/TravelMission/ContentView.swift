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

    init(
        regionService: any RegionFetching = RegionAPIService(),
        routeService: any RoutePlanning = RouteAPIService()
    ) {
        self.regionService = regionService
        self.routeService = routeService
    }

    var body: some View {
        NavigationStack {
            TravelSetupView(
                viewModel: TravelSetupViewModel(
                    regionService: regionService,
                    routeService: routeService
                )
            )
        }
    }
}

#Preview {
    ContentView(
        regionService: PreviewRegionAPIService(),
        routeService: PreviewRouteAPIService()
    )
}

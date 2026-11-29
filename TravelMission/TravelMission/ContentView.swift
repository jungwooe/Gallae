//
//  ContentView.swift
//  TravelMission
//
//  Created by 정우 on 11/29/26.
//

import SwiftUI

struct ContentView: View {
    private let regionService: any RegionFetching

    init(regionService: any RegionFetching = RegionAPIService()) {
        self.regionService = regionService
    }

    var body: some View {
        NavigationStack {
            TravelSetupView(viewModel: TravelSetupViewModel(regionService: regionService))
        }
    }
}

#Preview {
    ContentView(regionService: PreviewRegionAPIService())
}

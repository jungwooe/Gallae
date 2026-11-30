//
//  TravelMissionApp.swift
//  TravelMission
//
//  Created by 정우 on 11/29/26.
//

import SwiftData
import SwiftUI

@main
struct TravelMissionApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(for: [ArchivedTrip.self, ArchivedMissionRecord.self])
    }
}

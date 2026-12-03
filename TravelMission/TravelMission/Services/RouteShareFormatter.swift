import Foundation

/// 확정 전 AI 추천 동선을 카카오톡 등 메신저에 붙여넣기 좋게 정돈된 텍스트로 변환하는 순수 포매터.
nonisolated enum RouteShareFormatter {
    static func shareSubject(for route: RoutePlan) -> String {
        if route.totalDays > 1 {
            return "[TravelMission] \(route.regionName) \(route.duration.title) 추천 코스"
        }
        return "[TravelMission] \(route.regionName) 추천 여행 코스"
    }

    static func format(
        route: RoutePlan,
        startTime: String? = nil
    ) -> String {
        let resolvedStartTime = resolveStartTime(startTime, route: route)
        let relationshipTitle = CompanionRelationship(rawValue: route.relationship)?.title ?? route.relationship

        var lines: [String] = []
        if route.totalDays > 1 {
            let uniqueNames = orderedUniqueRegionNames(from: route.days)
            let headlineRegion: String
            if uniqueNames.count > 1 {
                headlineRegion = "\(route.regionName) 외 \(uniqueNames.count - 1)곳"
            } else {
                headlineRegion = route.regionName
            }
            lines.append("🗺️ [\(headlineRegion)] \(route.duration.title) 추천 코스")
        } else {
            lines.append("🗺️ [\(route.regionName)] 추천 여행 코스")
        }

        lines.append("• 출발: \(resolvedStartTime) · 이동: \(route.transport.title)")
        lines.append("• 일정: \(route.duration.title) · 동행: \(route.partySize.title) \(relationshipTitle)")
        lines.append("• 총 거리: \(String(format: "%.2f", route.totalDistanceKm))km · 이동 약 \(route.totalTravelMinutes)분")

        for day in route.days {
            lines.append("")
            let dayStart = day.stops.first?.arrivalTime ?? (day.dayNumber == 1 ? resolvedStartTime : "10:00")
            if route.days.count > 1 {
                lines.append("📅 \(day.dayNumber)일차 · \(day.regionName) (\(dayStart) 출발)")
            } else {
                lines.append("📅 일정 타임라인 (\(dayStart) 출발)")
            }

            if day.stops.isEmpty {
                lines.append("  (배정된 장소가 없어요)")
                continue
            }

            for stop in day.stops {
                let categoryBadge = formattedCategoryBadge(for: stop)
                lines.append("\(stop.order). \(stop.arrivalTime)–\(stop.departureTime) [\(categoryBadge)] \(stop.place.name)")
                let summary = stop.place.signature.trimmingCharacters(in: .whitespacesAndNewlines)
                if !summary.isEmpty {
                    lines.append("   ↳ \(summary)")
                }
            }
        }

        lines.append("")
        lines.append("✨ TravelMission AI 추천 동선")
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private static func resolveStartTime(_ explicit: String?, route: RoutePlan) -> String {
        if let explicit {
            let trimmed = explicit.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return route.days.first?.stops.first?.arrivalTime ?? RouteStartTimePreset.defaultValue
    }

    private static func orderedUniqueRegionNames(from days: [DayRoute]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for day in days where !seen.contains(day.regionName) {
            seen.insert(day.regionName)
            result.append(day.regionName)
        }
        return result
    }

    private static func formattedCategoryBadge(for stop: RouteStopItem) -> String {
        let baseCategory = stop.place.category.title
        let slot = stop.slotLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !slot.isEmpty else { return baseCategory }

        if stop.place.category == .restaurant && (slot == "점심 식사" || slot == "저녁 식사") {
            return "\(baseCategory) · \(slot)"
        }
        return baseCategory
    }
}

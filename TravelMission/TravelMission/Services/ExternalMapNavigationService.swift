import Foundation
import SwiftUI
import UIKit

// MARK: - 외부 지도 앱 길찾기 목적지 모델

nonisolated struct MapNavigationDestination: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let latitude: Double
    let longitude: Double
    let transport: TransportMode?

    init(
        id: String,
        name: String,
        latitude: Double,
        longitude: Double,
        transport: TransportMode? = nil
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.transport = transport
    }

    init(place: RoutePlace, transport: TransportMode? = nil) {
        self.id = place.id
        self.name = place.name
        self.latitude = place.lat
        self.longitude = place.lng
        self.transport = transport
    }
}

// MARK: - 지원 지도 앱 (네이버 지도 · 카카오맵 · 애플 지도)

enum ExternalMapApp: String, CaseIterable, Identifiable, Sendable {
    case naverMap
    case kakaoMap
    case appleMaps

    var id: String { rawValue }

    var title: String {
        switch self {
        case .naverMap: "네이버 지도"
        case .kakaoMap: "카카오맵"
        case .appleMaps: "애플 지도"
        }
    }
}

// MARK: - 딥링크 생성 및 앱 미설치/시뮬레이터 자동 폴백 실행기

enum ExternalMapNavigator {
    private static let appBundleIdentifier = Bundle.main.bundleIdentifier ?? "com.jungwoolee.TravelMission"

    static func open(_ app: ExternalMapApp, to destination: MapNavigationDestination) {
        let candidates = candidateURLs(for: app, destination: destination)
        openFirstAvailable(candidates)
    }

    static func candidateURLs(
        for app: ExternalMapApp,
        destination: MapNavigationDestination
    ) -> [URL] {
        switch app {
        case .naverMap:
            return [
                naverAppURL(for: destination),
                naverWebFallbackURL(for: destination),
                appleMapsAppURL(for: destination),
                appleMapsWebFallbackURL(for: destination)
            ].compactMap { $0 }

        case .kakaoMap:
            return [
                kakaoAppURL(for: destination),
                kakaoWebFallbackURL(for: destination),
                appleMapsAppURL(for: destination),
                appleMapsWebFallbackURL(for: destination)
            ].compactMap { $0 }

        case .appleMaps:
            return [
                appleMapsAppURL(for: destination),
                appleMapsWebFallbackURL(for: destination)
            ].compactMap { $0 }
        }
    }

    // MARK: - URL Builders

    private static func naverAppURL(for destination: MapNavigationDestination) -> URL? {
        let modePath: String
        switch destination.transport {
        case .walking: modePath = "walk"
        case .car: modePath = "car"
        case .publicTransit, nil: modePath = "public"
        }

        var components = URLComponents()
        components.scheme = "nmap"
        components.host = "route"
        components.path = "/\(modePath)"
        components.queryItems = [
            URLQueryItem(name: "dlat", value: formattedCoord(destination.latitude)),
            URLQueryItem(name: "dlng", value: formattedCoord(destination.longitude)),
            URLQueryItem(name: "dname", value: destination.name),
            URLQueryItem(name: "appname", value: appBundleIdentifier)
        ]
        return components.url
    }

    private static func naverWebFallbackURL(for destination: MapNavigationDestination) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "m.map.naver.com"
        components.path = "/search2/search.naver"
        components.queryItems = [
            URLQueryItem(name: "query", value: destination.name)
        ]
        return components.url
    }

    private static func kakaoAppURL(for destination: MapNavigationDestination) -> URL? {
        let byMode: String
        switch destination.transport {
        case .walking: byMode = "FOOT"
        case .car: byMode = "CAR"
        case .publicTransit, nil: byMode = "PUBLICTRANSIT"
        }

        var components = URLComponents()
        components.scheme = "kakaomap"
        components.host = "route"
        components.queryItems = [
            URLQueryItem(
                name: "ep",
                value: "\(formattedCoord(destination.latitude)),\(formattedCoord(destination.longitude))"
            ),
            URLQueryItem(name: "by", value: byMode)
        ]
        return components.url
    }

    private static func kakaoWebFallbackURL(for destination: MapNavigationDestination) -> URL? {
        let safeName = destination.name
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "/", with: " ")
        let lat = formattedCoord(destination.latitude)
        let lng = formattedCoord(destination.longitude)
        let rawSegment = "\(safeName),\(lat),\(lng)"
        guard let encoded = rawSegment.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://map.kakao.com/link/to/\(encoded)")
    }

    private static func appleMapsAppURL(for destination: MapNavigationDestination) -> URL? {
        var components = URLComponents()
        components.scheme = "maps"
        components.queryItems = appleMapsQueryItems(for: destination)
        return components.url
    }

    private static func appleMapsWebFallbackURL(for destination: MapNavigationDestination) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "maps.apple.com"
        components.path = "/"
        components.queryItems = appleMapsQueryItems(for: destination)
        return components.url
    }

    private static func appleMapsQueryItems(for destination: MapNavigationDestination) -> [URLQueryItem] {
        let dirFlag: String
        switch destination.transport {
        case .walking: dirFlag = "w"
        case .car: dirFlag = "d"
        case .publicTransit, nil: dirFlag = "r"
        }
        return [
            URLQueryItem(
                name: "daddr",
                value: "\(formattedCoord(destination.latitude)),\(formattedCoord(destination.longitude))"
            ),
            URLQueryItem(name: "q", value: destination.name),
            URLQueryItem(name: "dirflg", value: dirFlag)
        ]
    }

    private static func formattedCoord(_ value: Double) -> String {
        String(format: "%.6f", value)
    }

    // MARK: - Safe Open With Automatic Fallback (iOS 27+ async open without deprecated canOpenURL)

    private static func openFirstAvailable(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            let application = UIApplication.shared
            for url in urls {
                let opened = await application.open(url)
                if opened {
                    return
                }
            }
        }
    }
}

// MARK: - Reusable SwiftUI Confirmation Dialog Modifier (SDK 27 Item-Driven)

private struct MapNavigationDialogModifier: ViewModifier {
    @Binding var destination: MapNavigationDestination?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "길찾기 앱 선택",
                item: $destination,
                titleVisibility: .visible
            ) { target in
                ForEach(ExternalMapApp.allCases) { app in
                    Button(app.title) {
                        HapticsManager.shared.playSelectionTick()
                        ExternalMapNavigator.open(app, to: target)
                    }
                }
                Button("취소", role: .cancel) {}
            } message: { target in
                Text("\(target.name) 목적지로 길찾기를 엽니다.")
            }
    }
}

extension View {
    func mapNavigationDialog(destination: Binding<MapNavigationDestination?>) -> some View {
        modifier(MapNavigationDialogModifier(destination: destination))
    }
}

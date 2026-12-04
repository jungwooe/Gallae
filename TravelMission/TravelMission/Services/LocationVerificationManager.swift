import CoreLocation
import Foundation
import Observation

#if DEBUG
nonisolated enum DebugGPSSimulationMode: String, CaseIterable, Identifiable, Sendable {
    case live
    case withinRadius
    case outOfRange

    var id: String { rawValue }

    var title: String {
        switch self {
        case .live: "실제 GPS"
        case .withinRadius: "반경 내 도착"
        case .outOfRange: "반경 밖(실내)"
        }
    }
}
#endif

/// CoreLocation 기반 현장 반경(150m / 250m) 확인 매니저.
/// 시뮬레이터 및 개발 테스트를 위한 위치 시뮬레이션(반경 내 도착 / 반경 밖 강제) 디버그 모드를 지원합니다.
@Observable
final class LocationVerificationManager: NSObject {
    private(set) var gpsState: GPSVerificationState = .idle
    private(set) var authorizationStatus: CLAuthorizationStatus
    var isLocationSimulationEnabled: Bool = false
    #if DEBUG
    var debugSimulationMode: DebugGPSSimulationMode = .live
    #endif

    private let locationManager: CLLocationManager
    private var locationContinuation: CheckedContinuation<CLLocation, Error>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        let manager = CLLocationManager()
        self.locationManager = manager
        self.authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    /// 현재 위치(또는 위치 시뮬레이션 좌표)가 목적지 반경 이내인지 검증합니다.
    func checkProximity(to target: MissionVerificationTarget) async {
        #if DEBUG
        if debugSimulationMode == .outOfRange {
            // 대형 장소 허용 반경(250m)도 확실히 초과하는 약 420m 거리 좌표로 강제 시뮬레이션
            let simulatedCoord = RouteCoordinatePoint(
                lat: target.targetCoordinate.lat + 0.0032,
                lng: target.targetCoordinate.lng + 0.0028
            )
            let simulatedDistance = distanceMeters(from: simulatedCoord, to: target.targetCoordinate)
            gpsState = .outOfRange(
                distanceMeters: simulatedDistance,
                allowedRadiusMeters: target.allowedRadiusMeters,
                coordinate: simulatedCoord,
                isSimulated: true
            )
            return
        }
        #endif

        // 디버그 토글: 위치 시뮬레이션 허용 시 목적지 인근(약 18m) 좌표로 즉시 통과 처리
        let shouldSimulateWithinRadius: Bool
        #if DEBUG
        shouldSimulateWithinRadius = isLocationSimulationEnabled || debugSimulationMode == .withinRadius
        #else
        shouldSimulateWithinRadius = isLocationSimulationEnabled
        #endif

        if shouldSimulateWithinRadius {
            let simulatedCoord = RouteCoordinatePoint(
                lat: target.targetCoordinate.lat + 0.00012,
                lng: target.targetCoordinate.lng + 0.00011
            )
            let simulatedDistance = distanceMeters(from: simulatedCoord, to: target.targetCoordinate)
            gpsState = .withinRadius(
                distanceMeters: simulatedDistance,
                allowedRadiusMeters: target.allowedRadiusMeters,
                coordinate: simulatedCoord,
                isSimulated: true
            )
            return
        }

        gpsState = .checking
        authorizationStatus = locationManager.authorizationStatus

        switch authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
            let updatedStatus = await waitForAuthorizationDecision()
            authorizationStatus = updatedStatus
            guard updatedStatus == .authorizedWhenInUse || updatedStatus == .authorizedAlways else {
                gpsState = .permissionDenied
                return
            }

        case .denied, .restricted:
            gpsState = .permissionDenied
            return

        case .authorizedWhenInUse, .authorizedAlways:
            break

        @unknown default:
            gpsState = .unavailable("위치 권한 상태를 확인할 수 없습니다.")
            return
        }

        do {
            let location = try await requestSingleLocation()
            let currentCoord = RouteCoordinatePoint(
                lat: location.coordinate.latitude,
                lng: location.coordinate.longitude
            )
            let meters = distanceMeters(from: currentCoord, to: target.targetCoordinate)

            if meters <= Double(target.allowedRadiusMeters) {
                gpsState = .withinRadius(
                    distanceMeters: meters,
                    allowedRadiusMeters: target.allowedRadiusMeters,
                    coordinate: currentCoord,
                    isSimulated: false
                )
            } else {
                gpsState = .outOfRange(
                    distanceMeters: meters,
                    allowedRadiusMeters: target.allowedRadiusMeters,
                    coordinate: currentCoord,
                    isSimulated: false
                )
            }
        } catch {
            gpsState = .unavailable("현재 위치를 가져오지 못했어요. 잠시 후 다시 시도하거나 아래 '현장 도착 미리 체험'을 켜보세요.")
        }
    }

    func setLocationSimulationEnabled(_ enabled: Bool, target: MissionVerificationTarget) async {
        isLocationSimulationEnabled = enabled
        #if DEBUG
        if enabled {
            debugSimulationMode = .withinRadius
        } else if debugSimulationMode == .withinRadius {
            debugSimulationMode = .live
        }
        #endif
        await checkProximity(to: target)
    }

    #if DEBUG
    func setDebugSimulationMode(_ mode: DebugGPSSimulationMode, target: MissionVerificationTarget) async {
        debugSimulationMode = mode
        isLocationSimulationEnabled = (mode == .withinRadius)
        await checkProximity(to: target)
    }
    #endif

    // MARK: - Private Helpers

    private func distanceMeters(from a: RouteCoordinatePoint, to b: RouteCoordinatePoint) -> Double {
        let locA = CLLocation(latitude: a.lat, longitude: a.lng)
        let locB = CLLocation(latitude: b.lat, longitude: b.lng)
        return (locA.distance(from: locB) * 10).rounded() / 10
    }

    private func waitForAuthorizationDecision() async -> CLAuthorizationStatus {
        for _ in 0..<40 {
            let status = locationManager.authorizationStatus
            if status != .notDetermined {
                return status
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return locationManager.authorizationStatus
    }

    private func requestSingleLocation() async throws -> CLLocation {
        cancelPendingLocationRequest()

        return try await withCheckedThrowingContinuation { continuation in
            self.locationContinuation = continuation
            self.locationManager.requestLocation()

            self.timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard !Task.isCancelled, let self else { return }
                if let pending = self.locationContinuation {
                    self.locationContinuation = nil
                    pending.resume(throwing: LocationRequestError.timedOut)
                }
            }
        }
    }

    private func cancelPendingLocationRequest() {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = locationContinuation {
            locationContinuation = nil
            pending.resume(throwing: LocationRequestError.cancelled)
        }
    }

    private func finishLocationRequest(with result: Result<CLLocation, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let pending = locationContinuation else { return }
        locationContinuation = nil
        pending.resume(with: result)
    }
}

extension LocationVerificationManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            self?.authorizationStatus = status
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor [weak self] in
            self?.finishLocationRequest(with: .success(latest))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finishLocationRequest(with: .failure(error))
        }
    }
}

private enum LocationRequestError: Error {
    case timedOut
    case cancelled
}

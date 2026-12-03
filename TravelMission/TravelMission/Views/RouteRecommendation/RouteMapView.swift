import MapKit
import SwiftUI

struct RouteMapView: View {
    let stops: [RouteStopItem]
    let polylineCoordinates: [CLLocationCoordinate2D]
    let selectedPlaceID: String?
    let cameraFitTrigger: Int
    let sheetHeightFraction: CGFloat
    let onSelectStop: (RouteStopItem) -> Void

    @State private var cameraPosition: MapCameraPosition = .automatic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Map(position: $cameraPosition) {
            // 순서대로 연결되는 이동 경로 Polyline (장소 교체 시 실시간 갱신)
            if polylineCoordinates.count >= 2 {
                MapPolyline(coordinates: polylineCoordinates)
                    .stroke(
                        Color.accentColor.opacity(0.85),
                        style: StrokeStyle(
                            lineWidth: 4,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            }

            // 순서 번호가 적힌 커스텀 마커 Annotation
            ForEach(stops) { stop in
                Annotation(stop.place.name, coordinate: stop.place.coordinate, anchor: .bottom) {
                    NumberedRouteMarker(
                        order: stop.order,
                        title: stop.place.name,
                        category: stop.place.category,
                        isSelected: selectedPlaceID == stop.place.id,
                        action: { onSelectStop(stop) }
                    )
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onAppear {
            fitCameraToRoute(animated: false)
        }
        .onChange(of: cameraFitTrigger) { _, _ in
            fitCameraToRoute(animated: true)
        }
        .onChange(of: selectedPlaceID) { _, newID in
            guard let newID, let target = stops.first(where: { $0.place.id == newID }) else { return }
            focusCamera(on: target)
        }
    }

    private func fitCameraToRoute(animated: Bool) {
        guard !polylineCoordinates.isEmpty else { return }

        let lats = polylineCoordinates.map(\.latitude)
        let lngs = polylineCoordinates.map(\.longitude)
        guard
            let minLat = lats.min(),
            let maxLat = lats.max(),
            let minLng = lngs.min(),
            let maxLng = lngs.max()
        else { return }

        let latSpan = max((maxLat - minLat) * 1.65, 0.012)
        let lngSpan = max((maxLng - minLng) * 1.55, 0.012)

        // 하단 시트가 가리는 영역만큼 지도 중심을 남쪽으로 내려 마커가 상단에 여유 있게 보이도록 보정
        let southBias = latSpan * Double(min(max(sheetHeightFraction, 0.25), 0.68)) * 0.44
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2 - southBias,
            longitude: (minLng + maxLng) / 2
        )

        let region = MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lngSpan)
        )

        if animated && !reduceMotion {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                cameraPosition = .region(region)
            }
        } else {
            cameraPosition = .region(region)
        }
    }

    private func focusCamera(on stop: RouteStopItem) {
        let span = MKCoordinateSpan(latitudeDelta: 0.014, longitudeDelta: 0.014)
        let southBias = span.latitudeDelta * Double(min(max(sheetHeightFraction, 0.25), 0.68)) * 0.36
        let center = CLLocationCoordinate2D(
            latitude: stop.place.lat - southBias,
            longitude: stop.place.lng
        )
        let region = MKCoordinateRegion(center: center, span: span)

        if reduceMotion {
            cameraPosition = .region(region)
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                cameraPosition = .region(region)
            }
        }
    }
}

// MARK: - 순서 번호 커스텀 마커

private struct NumberedRouteMarker: View {
    let order: Int
    let title: String
    let category: PlaceCategory
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if isSelected {
                    Text(title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.regularMaterial, in: Capsule())
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
                }

                VStack(spacing: 0) {
                    ZStack {
                        Circle()
                            .fill(category.tintColor)
                            .frame(width: isSelected ? 36 : 30, height: isSelected ? 36 : 30)
                            .overlay {
                                Circle()
                                    .strokeBorder(.white, lineWidth: isSelected ? 2.5 : 2)
                            }
                            .shadow(color: .black.opacity(0.22), radius: isSelected ? 6 : 3, y: 2)

                        Text("\(order)")
                            .font(isSelected ? .subheadline.weight(.bold) : .caption.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }

                    // 핀 꼬리 포인터
                    MarkerPointerTriangle()
                        .fill(category.tintColor)
                        .frame(width: 10, height: 6)
                        .offset(y: -1)
                }
            }
            .scaleEffect(isSelected && !reduceMotion ? 1.06 : 1.0)
            .animation(
                reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.68),
                value: isSelected
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(order)번 장소 \(title), \(category.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MarkerPointerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

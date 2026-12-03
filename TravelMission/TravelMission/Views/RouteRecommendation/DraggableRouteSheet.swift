import SwiftUI

enum RouteSheetDetent: CaseIterable, Equatable {
    case compact
    case half
    case expanded

    var heightFraction: CGFloat {
        switch self {
        case .compact: 0.28
        case .half: 0.68
        case .expanded: 0.88
        }
    }
}

struct DraggableRouteSheet: View {
    let route: RoutePlan
    let currentDay: DayRoute
    let selectedDayIndex: Int
    let selectedPlaceID: String?
    let selectedStartTime: String
    let isUpdatingStartTime: Bool
    let swappingStopIndex: Int?
    let isRerollingRoute: Bool
    let courseBadge: RouteCourseBadgeKind
    @Binding var detent: RouteSheetDetent
    let containerHeight: CGFloat
    let onSelectDay: (Int) -> Void
    let onSelectStartTime: (String) -> Void
    let onSelectStop: (RouteStopItem) -> Void
    let onOpenDetail: (Int, RouteStopItem) -> Void
    let onNavigateStop: (RouteStopItem) -> Void
    let onSwapStop: (Int) -> Void
    let onRerollRoute: (() -> Void)?

    @State private var dragTranslation: CGFloat = 0
    @State private var lastCrossedDetent: RouteSheetDetent?
    @Namespace private var dayTabNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    private var currentHeight: CGFloat {
        let base = containerHeight * detent.heightFraction
        let proposed = base - dragTranslation
        let minH = max(
            containerHeight * RouteSheetDetent.compact.heightFraction * 0.88,
            min(148, containerHeight * 0.45)
        )
        let maxH = min(
            containerHeight * RouteSheetDetent.expanded.heightFraction * 1.02,
            containerHeight
        )
        return min(max(proposed, minH), max(minH, maxH))
    }

    var body: some View {
        VStack(spacing: 0) {
            // 드래그 핸들 + 일차 전환 칩 + 요약 헤더
            sheetHeader
                .contentShape(Rectangle())
                .gesture(sheetDragGesture)

            Rectangle()
                .fill(Color(.separator).opacity(0.4))
                .frame(height: 0.5)

            // 타임라인 리스트
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if let note = route.note {
                            HStack(spacing: 8) {
                                Image(systemName: "info.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)

                                Text(note)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .padding(.bottom, 14)
                        }

                        if currentDay.stops.isEmpty {
                            ContentUnavailableView {
                                Label("표시할 추천 코스가 없어요", systemImage: "map")
                                    .font(.headline.weight(.bold))
                            } description: {
                                Text("현재 일차에 배치된 장소가 비어 있어요. 새 코스를 다시 받아보세요.")
                                    .font(.footnote)
                            } actions: {
                                if let onRerollRoute {
                                    Button(action: onRerollRoute) {
                                        Label("새 코스 다시 추천받기", systemImage: "shuffle")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 10)
                                            .background(Color.accentColor, in: Capsule())
                                    }
                                    .buttonStyle(.tactileSelection)
                                }
                            }
                            .padding(.vertical, 20)
                        } else {
                            ForEach(Array(currentDay.stops.enumerated()), id: \.element.order) { index, stop in
                                TimelineStopRow(
                                    stop: stop,
                                    transport: route.transport,
                                    isFirst: index == 0,
                                    isLast: index == currentDay.stops.count - 1,
                                    isSelected: selectedPlaceID == stop.place.id,
                                    isSwapping: swappingStopIndex == index,
                                    isAnySwapping: swappingStopIndex != nil || isRerollingRoute || isUpdatingStartTime,
                                    onSelect: { onSelectStop(stop) },
                                    onOpenDetail: { onOpenDetail(index, stop) },
                                    onNavigate: { onNavigateStop(stop) },
                                    onSwap: { onSwapStop(index) }
                                )
                                .id(stop.place.id)
                            }
                        }
                    }
                    .opacity(isUpdatingStartTime ? 0.58 : 1.0)
                    .animation(
                        reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.78),
                        value: isUpdatingStartTime
                    )
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                }
                .overlay(alignment: .top) {
                    if isUpdatingStartTime {
                        HStack(spacing: 7) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("\(selectedStartTime) 출발 기준으로 동선 재계산 중...")
                                .font(.caption2.weight(.semibold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(.regularMaterial, in: Capsule())
                        .overlay {
                            Capsule()
                                .strokeBorder(Color.accentColor.opacity(0.26), lineWidth: 0.8)
                        }
                        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                        .padding(.top, 8)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                    }
                }
                .animation(
                    reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.32, dampingFraction: 0.76),
                    value: isUpdatingStartTime
                )
                .onChange(of: selectedPlaceID) { _, newID in
                    guard let newID else { return }
                    if reduceMotion {
                        proxy.scrollTo(newID, anchor: .center)
                    } else {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(height: currentHeight)
        .frame(maxWidth: .infinity)
        .background {
            // 하단 Safe Area 끝까지 완전히 밀착시켜 지도가 아래로 비치지 않도록 처리
            UnevenRoundedRectangle(
                topLeadingRadius: 24,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 24,
                style: .continuous
            )
            .fill(Color(.systemGroupedBackground))
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 24,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 24,
                    style: .continuous
                )
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.7)
            }
            .shadow(color: .black.opacity(0.14), radius: 14, y: -3)
            .ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: - 시트 헤더 (일차 전환 탭 포함)

    private var sheetHeader: some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color(.tertiaryLabel))
                .frame(width: 36, height: 5)
                .padding(.top, 8)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 7) {
                // 다일 여행(1박 2일 이상)일 때 1일차 / 2일차 / 3일차 전환 칩 바 표시
                if route.days.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(route.days.enumerated()), id: \.element.dayNumber) { idx, day in
                                let isSelected = idx == selectedDayIndex
                                Button {
                                    onSelectDay(idx)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("\(day.dayNumber)일차")
                                            .font(.footnote.weight(.semibold))
                                            .fontDesign(.rounded)
                                            .monospacedDigit()

                                        Text(day.regionName)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                                    }
                                    .foregroundStyle(isSelected ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background {
                                        if isSelected {
                                            Capsule()
                                                .fill(Color.accentColor)
                                                .matchedGeometryEffect(id: "dayChipActive", in: dayTabNamespace)
                                        } else {
                                            Capsule()
                                                .fill(Color(.secondarySystemGroupedBackground))
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(day.dayNumber)일차 \(day.regionName)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    Text(currentDay.regionName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)

                    CourseOriginBadge(badge: courseBadge)

                    Spacer(minLength: 4)

                    Button {
                        haptics.playSelectionTick()
                        withAnimation(snapAnimation) {
                            detent = detent == .expanded ? .half : .expanded
                        }
                    } label: {
                        Image(systemName: detent == .expanded ? "chevron.down" : "chevron.up")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(detent == .expanded ? "일정 시트 축소" : "일정 시트 펼치기")
                }

                Text(route.conditionSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        routeMetricsRow
                        Spacer(minLength: 4)
                        StartTimeMenuChip(
                            selectedStartTime: selectedStartTime,
                            isUpdating: isUpdatingStartTime,
                            isDisabled: isRerollingRoute || swappingStopIndex != nil,
                            isMultiDay: route.totalDays > 1,
                            onSelectStartTime: onSelectStartTime
                        )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        routeMetricsRow
                        StartTimeMenuChip(
                            selectedStartTime: selectedStartTime,
                            isUpdating: isUpdatingStartTime,
                            isDisabled: isRerollingRoute || swappingStopIndex != nil,
                            isMultiDay: route.totalDays > 1,
                            onSelectStartTime: onSelectStartTime
                        )
                    }
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 18)
            .padding(.bottom, 10)
        }
    }

    private var routeMetricsRow: some View {
        HStack(spacing: 12) {
            RouteMetricLabel(
                icon: "point.topleft.down.to.point.bottomright.curvepath.fill",
                text: String(format: "%.2f km", currentDay.totalDistanceKm)
            )

            RouteMetricLabel(
                icon: route.transport.iconName,
                text: "이동 \(currentDay.totalTravelMinutes)분"
            )

            if route.transport == .publicTransit {
                RouteMetricLabel(
                    icon: "tram.fill",
                    text: "환승 \(currentDay.transitHopCount)회"
                )
            } else {
                RouteMetricLabel(
                    icon: "mappin.and.ellipse",
                    text: "\(currentDay.stops.count)곳"
                )
            }
        }
    }

    // MARK: - 드래그 제스처 + 임계값 햅틱 (Gate-and-Rearm)

    private var sheetDragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                dragTranslation = value.translation.height
                let nearest = nearestDetent(forHeight: currentHeight)
                if nearest != lastCrossedDetent {
                    lastCrossedDetent = nearest
                    haptics.playSelectionTick()
                }
            }
            .onEnded { value in
                let predictedHeight = (containerHeight * detent.heightFraction) - value.predictedEndTranslation.height
                let targetDetent = nearestDetent(forHeight: predictedHeight)
                lastCrossedDetent = nil

                if targetDetent != detent {
                    haptics.playDrawerExpand()
                }

                withAnimation(snapAnimation) {
                    detent = targetDetent
                    dragTranslation = 0
                }
            }
    }

    private func nearestDetent(forHeight height: CGFloat) -> RouteSheetDetent {
        let fraction = height / max(containerHeight, 1)
        return RouteSheetDetent.allCases.min { lhs, rhs in
            abs(lhs.heightFraction - fraction) < abs(rhs.heightFraction - fraction)
        } ?? .half
    }

    private var snapAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.16)
            : .spring(response: 0.36, dampingFraction: 0.80)
    }
}

// MARK: - 하단 고정 CTA 바 (safeAreaInset 전용 · 이중 여백 제거)

struct RouteStartTripBottomBar: View {
    let isCreatingRoom: Bool
    let isDisabled: Bool
    let onStartTrip: () -> Void

    var body: some View {
        Button(action: onStartTrip) {
            HStack(spacing: 8) {
                if isCreatingRoom {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                    Text("동행자 방 생성 중...")
                        .font(.headline)
                } else {
                    Image(systemName: "flag.checkered.2.crossed")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)

                    Text("이 코스로 여행 시작하기")
                        .font(.headline)

                    Image(systemName: "arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                Color.accentColor,
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .frame(maxWidth: 680)
        }
        .buttonStyle(.tactileSelection)
        .disabled(isDisabled)
        .accessibilityLabel(isCreatingRoom ? "동행자 방 생성 중" : "이 코스로 여행 시작하기")
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(.separator).opacity(0.45))
                .frame(height: 0.5)
        }
    }
}

private struct CourseOriginBadge: View {
    let badge: RouteCourseBadgeKind

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 3.5) {
            Image(systemName: badge.iconName)
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)

            Text(badge.title)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Color.accentColor.opacity(0.12), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
        .contentTransition(.opacity)
        .animation(
            reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.78),
            value: badge
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.title)
    }
}

private struct StartTimeMenuChip: View {
    let selectedStartTime: String
    let isUpdating: Bool
    let isDisabled: Bool
    let isMultiDay: Bool
    let onSelectStartTime: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Menu {
            Section(isMultiDay ? "1일차 출발 시간 선택" : "출발 시간 선택") {
                ForEach(RouteStartTimePreset.allCases) { preset in
                    Button {
                        onSelectStartTime(preset.rawValue)
                    } label: {
                        Label {
                            Text("\(preset.rawValue) · \(preset.menuSubtitle)")
                        } icon: {
                            Image(systemName: selectedStartTime == preset.rawValue ? "checkmark" : preset.iconName)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4.5) {
                if isUpdating {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color.accentColor)
                } else {
                    Image(systemName: "clock.fill")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }

                Text("\(selectedStartTime) 출발")
                    .font(.caption.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .opacity(0.75)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.8)
            }
            .fixedSize(horizontal: true, vertical: false)
            .animation(
                reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.65),
                value: selectedStartTime
            )
        }
        .disabled(isDisabled)
        .sensoryFeedback(.selection, trigger: selectedStartTime)
        .accessibilityLabel("출발 시간 \(selectedStartTime), 변경하려면 탭하세요")
    }
}

private struct RouteMetricLabel: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(text)
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.primary)
        }
    }
}

// MARK: - 개별 타임라인 행 + 장소 카드 ([길찾기] · [다른 곳으로 바꾸기] · 고도화 메타데이터 뱃지)

private struct TimelineStopRow: View {
    let stop: RouteStopItem
    let transport: TransportMode
    let isFirst: Bool
    let isLast: Bool
    let isSelected: Bool
    let isSwapping: Bool
    let isAnySwapping: Bool
    let onSelect: () -> Void
    let onOpenDetail: () -> Void
    let onNavigate: () -> Void
    let onSwap: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFirst {
                HStack(spacing: 12) {
                    ZStack {
                        Rectangle()
                            .fill(Color(.separator).opacity(0.6))
                            .frame(width: 2)
                    }
                    .frame(width: 44, height: 24)

                    HStack(spacing: 5) {
                        Image(systemName: stop.travelModeFromPrev.iconName)
                            .font(.caption2)
                            .accessibilityHidden(true)

                        Text("\(stop.travelModeFromPrev.label) \(stop.travelMinutesFromPrev)분 · \(String(format: "%.2f", stop.distanceKmFromPrev))km")
                            .font(.caption2.weight(.medium))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .foregroundStyle(stop.travelModeFromPrev == .transit ? Color.accentColor : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        stop.travelModeFromPrev == .transit
                            ? Color.accentColor.opacity(0.12)
                            : Color(.tertiarySystemFill).opacity(0.75),
                        in: Capsule()
                    )

                    Spacer()
                }
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(stop.place.category.tintColor)
                            .frame(width: 28, height: 28)

                        Text("\(stop.order)")
                            .font(.caption.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }

                    Text(stop.arrivalTime)
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    if !isLast {
                        Rectangle()
                            .fill(Color(.separator).opacity(0.55))
                            .frame(width: 2)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: 44)
                .padding(.top, 12)
                .accessibilityHidden(true)

                RouteStopCard(
                    stop: stop,
                    showParkingEmphasis: transport == .car,
                    isSelected: isSelected,
                    isSwapping: isSwapping,
                    isAnySwapping: isAnySwapping,
                    onSelect: onSelect,
                    onOpenDetail: onOpenDetail,
                    onNavigate: onNavigate,
                    onSwap: onSwap
                )
                .id(stop.place.id)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .scale(scale: 0.95).combined(with: .opacity),
                            removal: .scale(scale: 0.96).combined(with: .opacity)
                        )
                )
            }
        }
    }
}

private struct RouteStopCard: View {
    let stop: RouteStopItem
    let showParkingEmphasis: Bool
    let isSelected: Bool
    let isSwapping: Bool
    let isAnySwapping: Bool
    let onSelect: () -> Void
    let onOpenDetail: () -> Void
    let onNavigate: () -> Void
    let onSwap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Button(action: onSelect) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Label(stop.slotLabel, systemImage: stop.place.category.iconName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(stop.place.category.tintColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(
                                    stop.place.category.tintColor.opacity(0.12),
                                    in: Capsule()
                                )

                            Text("\(stop.arrivalTime)–\(stop.departureTime)")
                                .font(.caption2)
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }

                        Text(stop.place.name)
                            .font(.headline)
                            .foregroundStyle(.primary)

                        Text(stop.place.signature)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Button(action: onOpenDetail) {
                    HStack(spacing: 3) {
                        Text("상세")
                            .font(.caption2.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                }
                .buttonStyle(.tactileSelection)
                .accessibilityLabel("\(stop.place.name) 상세 정보 보기")
            }

            // 고도화된 장소 메타데이터 뱃지 (영업시간 · 정기 휴무 · 브레이크 타임 · 도보 난이도 · 주차)
            PlaceMetadataBadgesView(
                place: stop.place,
                emphasizeParking: showParkingEmphasis
            )

            Rectangle()
                .fill(Color(.separator).opacity(0.28))
                .frame(height: 0.5)

            // 하단 액션 바: [길찾기] + [다른 곳으로 바꾸기]
            HStack(spacing: 8) {
                Button(action: onNavigate) {
                    Label("길찾기", systemImage: "location.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Color(.tertiarySystemGroupedBackground),
                            in: Capsule()
                        )
                }
                .buttonStyle(.tactileSelection)
                .accessibilityLabel("\(stop.place.name) 길찾기")

                Button(action: onSwap) {
                    HStack(spacing: 5) {
                        if isSwapping {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        Text(isSwapping ? "장소 교체 중..." : "다른 곳으로 바꾸기")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(
                        Color.accentColor.opacity(0.12),
                        in: Capsule()
                    )
                }
                .buttonStyle(.tactileSelection)
                .disabled(isAnySwapping)
                .accessibilityLabel("\(stop.place.name) 다른 곳으로 바꾸기")
            }
        }
        .padding(12)
        .background(
            isSelected ? Color.accentColor.opacity(0.08) : Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle()
                    .fill(stop.place.category.tintColor)
                    .frame(width: 3)
            }
        }
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

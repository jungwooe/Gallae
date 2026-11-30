import SwiftUI

// MARK: - Wrapping Flow Layout for Enriched Place Metadata Badges

struct MetadataFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + horizontalSpacing
            totalWidth = max(totalWidth, min(currentX - horizontalSpacing, maxWidth))
        }

        return CGSize(width: totalWidth, height: currentY + lineHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Reusable Enriched Metadata Badges Strip (코스 추천 카드 & 상세 시트 공용)

struct PlaceMetadataBadgesView: View {
    let place: RoutePlace
    var emphasizeParking: Bool = false

    var body: some View {
        MetadataFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            if let hoursText = place.operatingHoursCompactText {
                PlaceMetadataPill(
                    icon: "clock.fill",
                    text: hoursText,
                    tint: .secondary,
                    useMonospacedDigits: true
                )
            }

            if let closedText = place.closedDaysBadgeText {
                PlaceMetadataPill(
                    icon: "calendar.badge.exclamationmark",
                    text: closedText,
                    tint: .red
                )
            }

            if let breakText = place.breakTimeBadgeText {
                PlaceMetadataPill(
                    icon: "pause.circle.fill",
                    text: breakText,
                    tint: .orange,
                    useMonospacedDigits: true
                )
            }

            if let difficulty = place.resolvedWalkDifficulty {
                PlaceMetadataPill(
                    icon: difficulty.iconName,
                    text: difficulty.badgeTitle,
                    tint: difficulty.tintColor
                )
            }

            PlaceMetadataPill(
                icon: "parkingsign.circle.fill",
                text: place.parkingStatusBadgeText,
                tint: emphasizeParking ? Color.accentColor : place.parkingTintColor,
                useMonospacedDigits: true
            )
        }
    }
}

private struct PlaceMetadataPill: View {
    let icon: String
    let text: String
    let tint: Color
    var useMonospacedDigits: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)

            Group {
                if useMonospacedDigits {
                    Text(text)
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                } else {
                    Text(text)
                        .font(.caption2.weight(.semibold))
                }
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            tint.opacity(0.11),
            in: Capsule()
        )
    }
}

// MARK: - Main View: 장소 상세 정보 시트 (고도화 메타데이터 + 길찾기 + 단일 스팟 교체)

struct PlaceDetailSheetTarget: Identifiable, Hashable {
    let stopIndex: Int
    let stop: RouteStopItem
    let transport: TransportMode

    var id: String { "\(stopIndex)-\(stop.place.id)" }
}

struct PlaceDetailSheet: View {
    let stop: RouteStopItem
    let transport: TransportMode
    let isSwapping: Bool
    let onSwap: (() -> Void)?

    @State private var mapDestination: MapNavigationDestination?
    @State private var appeared = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroHeaderCard
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 12)
                        .animation(staggerAnimation(index: 0), value: appeared)

                    enrichedMetadataCard
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 12)
                        .animation(staggerAnimation(index: 1), value: appeared)

                    if let missionText = resolvedMissionText {
                        missionPreviewCard(text: missionText)
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 12)
                            .animation(staggerAnimation(index: 2), value: appeared)
                    }
                }
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("장소 상세 정보")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") {
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomActionBar
            }
            .mapNavigationDialog(destination: $mapDestination)
            .onAppear {
                appeared = true
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    // MARK: - 1. 히어로 헤더 카드

    private var heroHeaderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label(stop.slotLabel, systemImage: stop.place.category.iconName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(stop.place.category.tintColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(stop.place.category.tintColor.opacity(0.13), in: Capsule())

                Text("\(stop.arrivalTime)–\(stop.departureTime)")
                    .font(.caption.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text("체류 \(stop.place.stayMinutes)분")
                    .font(.caption2.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(stop.place.name)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)

                Text(stop.place.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 10) {
                Rectangle()
                    .fill(stop.place.category.tintColor)
                    .frame(width: 3)
                    .clipShape(Capsule())

                VStack(alignment: .leading, spacing: 2) {
                    Text("대표 포인트")
                        .font(.caption2.weight(.bold).smallCaps())
                        .foregroundStyle(.secondary)

                    Text(stop.place.signature)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )

            PlaceMetadataBadgesView(
                place: stop.place,
                emphasizeParking: transport == .car
            )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    // MARK: - 2. 방문 전 필수 정보 (고도화된 장소 메타데이터 섹션)

    private var enrichedMetadataCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("방문 전 이용 안내")
                .font(.caption.weight(.bold).smallCaps())
                .foregroundStyle(.secondary)

            VStack(spacing: 12) {
                MetadataDetailRow(
                    icon: "clock.fill",
                    iconTint: .accentColor,
                    title: "영업시간",
                    value: stop.place.operatingHoursDetailText,
                    subtitle: nil,
                    useMonospacedDigits: true
                )

                metadataDivider

                MetadataDetailRow(
                    icon: "calendar.badge.exclamationmark",
                    iconTint: stop.place.closedDaysBadgeText != nil ? .red : .green,
                    title: "정기 휴무",
                    value: stop.place.closedDaysDetailText,
                    subtitle: stop.place.closedDaysBadgeText != nil ? "방문 요일에 맞춰 운영 여부를 확인해 주세요" : nil
                )

                metadataDivider

                MetadataDetailRow(
                    icon: "pause.circle.fill",
                    iconTint: stop.place.breakTimeDetailText != nil ? .orange : .secondary,
                    title: "브레이크 타임",
                    value: stop.place.breakTimeDetailText ?? "별도 브레이크 타임 없음",
                    subtitle: stop.place.breakTimeDetailText != nil ? "해당 시간대에는 입장이 제한될 수 있어요" : nil,
                    useMonospacedDigits: true
                )

                metadataDivider

                if let difficulty = stop.place.resolvedWalkDifficulty {
                    MetadataDetailRow(
                        icon: difficulty.iconName,
                        iconTint: difficulty.tintColor,
                        title: "도보 난이도",
                        value: difficulty.badgeTitle,
                        subtitle: difficulty.detailDescription
                    )

                    metadataDivider
                }

                MetadataDetailRow(
                    icon: "parkingsign.circle.fill",
                    iconTint: stop.place.parkingTintColor,
                    title: "주차 안내",
                    value: stop.place.parkingStatusBadgeText,
                    subtitle: stop.place.parkingDetailText,
                    useMonospacedDigits: true
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    private var metadataDivider: some View {
        Rectangle()
            .fill(Color(.separator).opacity(0.35))
            .frame(height: 0.5)
            .padding(.leading, 42)
    }

    // MARK: - 3. 추천 사진 미션 미리보기

    private var resolvedMissionText: String? {
        if let rec = stop.recommendedMission?.trimmingCharacters(in: .whitespacesAndNewlines), !rec.isEmpty {
            return rec
        }
        if let first = stop.place.missionPrompts?.first?.trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty {
            return first
        }
        return nil
    }

    private func missionPreviewCard(text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "camera.viewfinder")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text("추천 현장 미션")
                    .font(.caption.weight(.bold).smallCaps())
                    .foregroundStyle(Color.accentColor)
            }

            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.accentColor.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 1)
        }
    }

    // MARK: - 하단 고정 액션 바 ([길찾기] + [다른 곳으로 바꾸기])

    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(.separator).opacity(0.45))
                .frame(height: 0.5)

            HStack(spacing: 10) {
                Button {
                    haptics.playSelectionTick()
                    mapDestination = MapNavigationDestination(place: stop.place, transport: transport)
                } label: {
                    Label("길찾기", systemImage: "location.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            Color.accentColor,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                }
                .buttonStyle(.tactileSelection)
                .accessibilityLabel("\(stop.place.name) 외부 지도 앱으로 길찾기")

                if let onSwap {
                    Button {
                        haptics.playRandomRoll()
                        dismiss()
                        onSwap()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .accessibilityHidden(true)
                            Text("다른 곳으로 바꾸기")
                                .font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 14)
                        .background(
                            Color.accentColor.opacity(0.13),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                    }
                    .buttonStyle(.tactileSelection)
                    .disabled(isSwapping)
                    .accessibilityLabel("\(stop.place.name) 다른 장소로 바꾸기")
                }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .background(.ultraThinMaterial)
    }

    private func staggerAnimation(index: Int) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.44, dampingFraction: 0.80).delay(Double(index) * 0.05)
    }
}

private struct MetadataDetailRow: View {
    let icon: String
    let iconTint: Color
    let title: String
    let value: String
    let subtitle: String?
    var useMonospacedDigits: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(iconTint)
                .frame(width: 30, height: 30)
                .background(iconTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Group {
                    if useMonospacedDigits {
                        Text(value)
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    } else {
                        Text(value)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                }

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Preview

#Preview("장소 상세 정보 시트") {
    let sampleRoute = LocalRouteFallbackPlanner.previewSampleRoute()
    let sampleStop = sampleRoute.days[0].stops[0]
    PlaceDetailSheet(
        stop: sampleStop,
        transport: .walking,
        isSwapping: false,
        onSwap: {}
    )
}

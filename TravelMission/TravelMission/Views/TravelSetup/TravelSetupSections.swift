import SwiftUI

// MARK: - 상단 헤더 (네이티브 HIG 여백·타이포그래피 위계)

struct TravelSetupHeaderView: View {
    let completedStepCount: Int
    let totalStepCount: Int
    let isReadyToStart: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom, spacing: 12) {
                Text("이동 방식과 동행에 맞춰\n서울 미션 코스를 준비해 드릴게요.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                HStack(spacing: 3) {
                    Text("\(completedStepCount)")
                        .contentTransition(.numericText())
                    Text("/")
                        .foregroundStyle(.tertiary)
                    Text("\(totalStepCount)")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(isReadyToStart ? Color.accentColor : .primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .accessibilityLabel("총 \(totalStepCount)개 항목 중 \(completedStepCount)개 선택 완료")
            }

            HStack(spacing: 6) {
                ForEach(0..<totalStepCount, id: \.self) { index in
                    Capsule()
                        .fill(
                            index < completedStepCount
                                ? Color.accentColor
                                : Color(.tertiarySystemFill)
                        )
                        .frame(height: 3.5)
                }
            }
            .animation(
                reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.78),
                value: completedStepCount
            )
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - 1. 이동수단 선택 섹션

struct TransportSectionView: View {
    let selectedTransport: TransportMode?
    let onSelect: (TransportMode) -> Void

    @ScaledMetric(relativeTo: .body) private var iconCircleSize: CGFloat = 42

    var body: some View {
        SetupSectionContainer(
            title: "이동수단",
            subtitle: "주 이동 방식에 맞춰 동선을 최적화합니다",
            isCompleted: selectedTransport != nil
        ) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                spacing: 10
            ) {
                ForEach(TransportMode.allCases) { mode in
                    TransportOptionTile(
                        mode: mode,
                        isSelected: selectedTransport == mode,
                        iconCircleSize: iconCircleSize,
                        action: { onSelect(mode) }
                    )
                }
            }
        }
    }
}

private struct TransportOptionTile: View {
    let mode: TransportMode
    let isSelected: Bool
    let iconCircleSize: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: mode.iconName)
                    .font(.title3.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.bounce, value: isSelected)
                    .foregroundStyle(isSelected ? .white : Color.accentColor)
                    .frame(width: iconCircleSize, height: iconCircleSize)
                    .background(
                        isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                        in: Circle()
                    )
                    .accessibilityHidden(true)

                VStack(spacing: 2) {
                    Text(mode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    Text(mode.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 110)
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 2. 여행 기간 선택 섹션

struct DurationSectionView: View {
    let selectedDuration: TripDuration?
    let onSelect: (TripDuration) -> Void

    var body: some View {
        SetupSectionContainer(
            title: "여행 기간",
            subtitle: "일정에 맞춰 미션 개수와 페이스를 조절합니다",
            isCompleted: selectedDuration != nil
        ) {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                ForEach(TripDuration.allCases) { duration in
                    DurationOptionTile(
                        duration: duration,
                        isSelected: selectedDuration == duration,
                        action: { onSelect(duration) }
                    )
                }
            }
        }
    }
}

private struct DurationOptionTile: View {
    let duration: TripDuration
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(duration.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    Text(duration.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.quaternaryLabel))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 3. 인원 및 동행 관계 선택 섹션 (스프링 물리 동적 확장)

struct PartyRelationshipSectionView: View {
    let selectedPartySize: PartySize?
    let selectedRelationship: CompanionRelationship?
    let availableRelationships: [CompanionRelationship]
    let onSelectPartySize: (PartySize) -> Void
    let onSelectRelationship: (CompanionRelationship) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SetupSectionContainer(
            title: "인원 및 동행",
            subtitle: "인원을 선택하면 어울리는 동행 관계가 나타납니다",
            isCompleted: selectedPartySize != nil && selectedRelationship != nil
        ) {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                    spacing: 8
                ) {
                    ForEach(PartySize.allCases) { size in
                        PartySizeTile(
                            size: size,
                            isSelected: selectedPartySize == size,
                            action: { onSelectPartySize(size) }
                        )
                    }
                }

                if let partySize = selectedPartySize {
                    VStack(alignment: .leading, spacing: 10) {
                        Rectangle()
                            .fill(Color(.separator).opacity(0.45))
                            .frame(height: 0.5)

                        Text("\(partySize.title) 동행 관계")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)

                        VStack(spacing: 8) {
                            ForEach(Array(availableRelationships.enumerated()), id: \.element.id) { index, relationship in
                                RelationshipOptionRow(
                                    relationship: relationship,
                                    isSelected: selectedRelationship == relationship,
                                    action: { onSelectRelationship(relationship) }
                                )
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .asymmetric(
                                            insertion: .move(edge: .top)
                                                .combined(with: .opacity)
                                                .animation(
                                                    .spring(response: 0.36, dampingFraction: 0.76)
                                                        .delay(Double(index) * 0.035)
                                                ),
                                            removal: .opacity
                                        )
                                )
                            }
                        }
                    }
                    .id(partySize.id)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .opacity
                            )
                    )
                } else {
                    Text("인원수를 먼저 선택해 주세요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
            }
        }
    }
}

private struct PartySizeTile: View {
    let size: PartySize
    let isSelected: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .footnote) private var iconSize: CGFloat = 32

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: size.iconName)
                    .font(.footnote.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? .white : Color.accentColor)
                    .frame(width: iconSize, height: iconSize)
                    .background(
                        isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                        in: Circle()
                    )
                    .accessibilityHidden(true)

                Text(size.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct RelationshipOptionRow: View {
    let relationship: CompanionRelationship
    let isSelected: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var iconBoxSize: CGFloat = 34

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: relationship.iconName)
                    .font(.subheadline.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? .white : Color.accentColor)
                    .frame(width: iconBoxSize, height: iconBoxSize)
                    .background(
                        isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(relationship.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    Text(relationship.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.body)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.quaternaryLabel))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                isSelected ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 4. 서울 5개 권역 선택 섹션

struct RegionSectionView: View {
    let mode: RegionSelectionMode
    let regions: [PilotRegion]
    let selectedRegion: PilotRegion?
    let dataSourceState: RegionDataSourceState
    let randomRollCount: Int
    let onSelectMode: (RegionSelectionMode) -> Void
    let onPickRandom: () -> Void
    let onSelectRegion: (PilotRegion) -> Void
    let onRefresh: () -> Void

    @Namespace private var modeSegmentNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SetupSectionContainer(
            title: "서울 권역",
            subtitle: "5개 파일럿 권역 중 랜덤 추천받거나 직접 선택하세요",
            isCompleted: selectedRegion != nil
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 4) {
                    ForEach(RegionSelectionMode.allCases) { item in
                        let isSelected = mode == item
                        Button {
                            onSelectMode(item)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.iconName)
                                    .font(.caption.weight(.semibold))
                                    .accessibilityHidden(true)
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                if isSelected {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                        .matchedGeometryEffect(id: "regionModeThumb", in: modeSegmentNamespace)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )

                if mode == .random {
                    randomModeView
                } else {
                    manualModeView
                }

                apiStatusRow
            }
        }
    }

    private var randomModeView: some View {
        VStack(spacing: 12) {
            Button(action: onPickRandom) {
                HStack(spacing: 12) {
                    Image(systemName: "dice.fill")
                        .font(.title3)
                        .symbolEffect(.bounce, value: randomRollCount)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(selectedRegion == nil ? "서울 5개 권역 랜덤 추천받기" : "다른 권역 다시 추천받기")
                            .font(.subheadline.weight(.bold))

                        Text("서촌·성수·연남·잠실·익선동 중 무작위 선정")
                            .font(.caption2)
                            .opacity(0.86)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "shuffle")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(
                    Color.accentColor,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)

            if let region = selectedRegion {
                RecommendedRegionPanel(region: region)
                    .id(region.id)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .scale(scale: 0.96).combined(with: .opacity),
                                removal: .opacity
                            )
                    )
            }
        }
    }

    private var manualModeView: some View {
        VStack(spacing: 0) {
            ForEach(Array(regions.enumerated()), id: \.element.id) { index, region in
                ManualRegionRow(
                    region: region,
                    isSelected: selectedRegion?.id == region.id,
                    action: { onSelectRegion(region) }
                )

                if index < regions.count - 1 {
                    Rectangle()
                        .fill(Color(.separator).opacity(0.4))
                        .frame(height: 0.5)
                        .padding(.leading, 58)
                }
            }
        }
        .background(
            Color(.tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var apiStatusRow: some View {
        HStack(spacing: 6) {
            switch dataSourceState {
            case .loading:
                ProgressView()
                    .controlSize(.mini)
                Text("권역 데이터 불러오는 중...")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .liveAPI:
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("로컬 백엔드(`/api/v1/regions`) 연동됨")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            case .fallbackSeed, .idle:
                Image(systemName: "server.rack")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("서울 5개 시드 권역 · 로컬 API 연동 준비됨")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(action: onRefresh) {
                Label("새로고침", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(dataSourceState == .loading)
        }
    }
}

private struct RecommendedRegionPanel: View {
    let region: PilotRegion

    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 38

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: region.iconName)
                    .font(.body.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: iconSize, height: iconSize)
                    .background(
                        Color.accentColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("추천 권역")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)

                    Text(region.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 4)

                Text(region.districtSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Text(region.summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            RegionTagStrip(tags: region.tags)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(.tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.accentColor)
                .frame(width: 3)
        }
        .compositingGroup()
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ManualRegionRow: View {
    let region: PilotRegion
    let isSelected: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 34

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Image(systemName: region.iconName)
                        .font(.subheadline.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? .white : Color.accentColor)
                        .frame(width: iconSize, height: iconSize)
                        .background(
                            isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(region.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)

                        Text(region.districtSummary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.body)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? Color.accentColor : Color(.quaternaryLabel))
                        .accessibilityHidden(true)
                }

                Text(region.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, iconSize + 12)

                RegionTagStrip(tags: region.tags)
                    .padding(.leading, iconSize + 12)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(isSelected ? Color.accentColor.opacity(0.08) : .clear)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct RegionTagStrip: View {
    let tags: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                }
            }
        }
    }
}

// MARK: - 하단 고정 CTA 바

struct TravelSetupBottomBar: View {
    let summaryText: String?
    let completedStepCount: Int
    let totalStepCount: Int
    let isReadyToStart: Bool
    let isLoading: Bool
    let onSubmit: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            if let summaryText {
                Text(summaryText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 680)
            }

            Button(action: onSubmit) {
                HStack(spacing: 8) {
                    if isLoading {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                        Text("최적 동선 계산 중...")
                            .font(.headline)
                    } else {
                        Text(
                            isReadyToStart
                                ? "AI 동선 추천받기"
                                : "조건을 모두 선택해 주세요 (\(completedStepCount)/\(totalStepCount))"
                        )
                        .font(.headline)

                        if isReadyToStart {
                            Image(systemName: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(
                    isReadyToStart ? Color.accentColor : Color(.quaternaryLabel),
                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)
            .disabled(!isReadyToStart || isLoading)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(.separator).opacity(0.45))
                .frame(height: 0.5)
        }
    }
}

// MARK: - 선택 완료 요약 시트 (Apple HIG Defaults Contract)

struct TravelSetupSummarySheet: View {
    let configuration: TravelSetupConfiguration
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("여행 조건이 준비되었어요")
                                .font(.headline)
                            Text("선택한 조건에 맞춰 서울 미션과 동선을 생성합니다.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("선택한 조건") {
                    LabeledContent("이동수단") {
                        Label(configuration.transport.title, systemImage: configuration.transport.iconName)
                            .foregroundStyle(.primary)
                    }
                    LabeledContent("여행 기간", value: configuration.duration.title)
                    LabeledContent(
                        "인원 및 동행",
                        value: "\(configuration.partySize.title) · \(configuration.relationship.title)"
                    )
                    LabeledContent(
                        configuration.regionSelectionMode == .random ? "권역 (랜덤 추천)" : "권역 (직접 선택)",
                        value: configuration.region.name
                    )
                }
            }
            .navigationTitle("여행 조건 요약")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("확인") {
                        dismiss()
                    }
                }
            }
        }
    }
}

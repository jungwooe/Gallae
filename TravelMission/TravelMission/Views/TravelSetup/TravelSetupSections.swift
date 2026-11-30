import SwiftUI

// MARK: - 위저드 단계별 히어로 헤더 + 이전 선택 요약 칩

struct WizardStepHeaderView: View {
    let step: TravelSetupStep
    let previousChips: [SelectedWizardChip]
    let onSelectChip: (TravelSetupStep) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !previousChips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(previousChips) { chip in
                            Button {
                                onSelectChip(chip.step)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: chip.iconName)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .accessibilityHidden(true)

                                    Text(chip.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    Color(.secondarySystemGroupedBackground),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.7)
                                }
                            }
                            .buttonStyle(.tactileSelection)
                            .accessibilityLabel("\(chip.step.shortLabel): \(chip.label)")
                            .accessibilityHint("탭하면 이 단계로 돌아가 선택을 수정합니다")
                        }
                    }
                    .padding(.vertical, 1)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(step.eyebrowLabel)
                    .font(.caption.weight(.bold))
                    .fontDesign(.monospaced)
                    .foregroundStyle(Color.accentColor)

                Text(step.headline)
                    .font(.title.weight(.bold))
                    .fontDesign(.serif)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(step.guidance)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 1단계: 이동수단 선택 (1화면 1선택 대형 카드)

struct TransportStepView: View {
    let selectedTransport: TransportMode?
    let onSelect: (TransportMode) -> Void

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var iconCircleSize: CGFloat = 56

    var body: some View {
        VStack(spacing: 14) {
            ForEach(Array(TransportMode.allCases.enumerated()), id: \.element.id) { index, mode in
                let isSelected = selectedTransport == mode
                TransportWizardCard(
                    mode: mode,
                    isSelected: isSelected,
                    iconCircleSize: iconCircleSize,
                    action: { onSelect(mode) }
                )
                .opacity(appeared || reduceMotion ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 16)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.12)
                        : .spring(response: 0.44, dampingFraction: 0.80)
                            .delay(Double(index) * 0.05),
                    value: appeared
                )
            }
        }
        .onAppear {
            appeared = true
        }
    }
}

private struct TransportWizardCard: View {
    let mode: TransportMode
    let isSelected: Bool
    let iconCircleSize: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: mode.iconName)
                    .font(.title2.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.bounce, value: isSelected)
                    .foregroundStyle(isSelected ? .white : Color.accentColor)
                    .frame(width: iconCircleSize, height: iconCircleSize)
                    .background(
                        isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(mode.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    Text(mode.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "chevron.right")
                    .font(isSelected ? .title3 : .subheadline.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(
                wizardCardBackground(isSelected: isSelected)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.55) : Color(.separator).opacity(0.22),
                        lineWidth: isSelected ? 1.8 : 0.8
                    )
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("탭하면 자동으로 다음 단계로 이동합니다")
    }
}

// MARK: - 2단계: 여행 기간 선택 (대형 2×2 카드)

struct DurationStepView: View {
    let selectedDuration: TripDuration?
    let onSelect: (TripDuration) -> Void

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(Array(TripDuration.allCases.enumerated()), id: \.element.id) { index, duration in
                let isSelected = selectedDuration == duration
                DurationWizardCard(
                    duration: duration,
                    isSelected: isSelected,
                    action: { onSelect(duration) }
                )
                .opacity(appeared || reduceMotion ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 16)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.12)
                        : .spring(response: 0.44, dampingFraction: 0.80)
                            .delay(Double(index) * 0.045),
                    value: appeared
                )
            }
        }
        .onAppear {
            appeared = true
        }
    }
}

private struct DurationWizardCard: View {
    let duration: TripDuration
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center) {
                    Text(duration.shortCode)
                        .font(.caption.weight(.bold))
                        .fontDesign(.monospaced)
                        .foregroundStyle(isSelected ? .white : Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                            in: Capsule()
                        )

                    Spacer(minLength: 4)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .symbolEffect(.bounce, value: isSelected)
                        .foregroundStyle(isSelected ? Color.accentColor : Color(.quaternaryLabel))
                        .accessibilityHidden(true)
                }

                Spacer(minLength: 8)

                VStack(alignment: .leading, spacing: 5) {
                    Text(duration.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        .minimumScaleFactor(0.85)
                        .lineLimit(1)

                    Text(duration.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 152, alignment: .leading)
            .background(
                wizardCardBackground(isSelected: isSelected)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.55) : Color(.separator).opacity(0.22),
                        lineWidth: isSelected ? 1.8 : 0.8
                    )
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("탭하면 자동으로 다음 단계로 이동합니다")
    }
}

// MARK: - 3단계: 여행 인원 선택 (대형 2×2 카드)

struct PartySizeStepView: View {
    let selectedPartySize: PartySize?
    let onSelect: (PartySize) -> Void

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var iconCircleSize: CGFloat = 52

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(Array(PartySize.allCases.enumerated()), id: \.element.id) { index, size in
                let isSelected = selectedPartySize == size
                PartySizeWizardCard(
                    size: size,
                    isSelected: isSelected,
                    iconCircleSize: iconCircleSize,
                    action: { onSelect(size) }
                )
                .opacity(appeared || reduceMotion ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 16)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.12)
                        : .spring(response: 0.44, dampingFraction: 0.80)
                            .delay(Double(index) * 0.045),
                    value: appeared
                )
            }
        }
        .onAppear {
            appeared = true
        }
    }
}

private struct PartySizeWizardCard: View {
    let size: PartySize
    let isSelected: Bool
    let iconCircleSize: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    Image(systemName: size.iconName)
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

                    Spacer(minLength: 4)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? Color.accentColor : Color(.quaternaryLabel))
                        .accessibilityHidden(true)
                }

                Spacer(minLength: 6)

                VStack(alignment: .leading, spacing: 5) {
                    Text(size.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        .lineLimit(1)

                    Text(size.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 158, alignment: .leading)
            .background(
                wizardCardBackground(isSelected: isSelected)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.55) : Color(.separator).opacity(0.22),
                        lineWidth: isSelected ? 1.8 : 0.8
                    )
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("탭하면 동행 관계 선택 단계로 자동 이동합니다")
    }
}

// MARK: - 4단계: 동행 관계 선택 (선택한 인원에 맞춘 대형 카드)

struct RelationshipStepView: View {
    let partySize: PartySize
    let selectedRelationship: CompanionRelationship?
    let availableRelationships: [CompanionRelationship]
    let onSelect: (CompanionRelationship) -> Void

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var iconBoxSize: CGFloat = 54

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: partySize.iconName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("\(partySize.title) 맞춤 동행 스타일")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.11), in: Capsule())

            ForEach(Array(availableRelationships.enumerated()), id: \.element.id) { index, relationship in
                let isSelected = selectedRelationship == relationship
                RelationshipWizardCard(
                    relationship: relationship,
                    isSelected: isSelected,
                    iconBoxSize: iconBoxSize,
                    action: { onSelect(relationship) }
                )
                .opacity(appeared || reduceMotion ? 1 : 0)
                .offset(y: appeared || reduceMotion ? 0 : 16)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.12)
                        : .spring(response: 0.44, dampingFraction: 0.80)
                            .delay(Double(index) * 0.05),
                    value: appeared
                )
            }
        }
        .onAppear {
            appeared = true
        }
    }
}

private struct RelationshipWizardCard: View {
    let relationship: CompanionRelationship
    let isSelected: Bool
    let iconBoxSize: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: relationship.iconName)
                    .font(.title3.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.bounce, value: isSelected)
                    .foregroundStyle(isSelected ? .white : Color.accentColor)
                    .frame(width: iconBoxSize, height: iconBoxSize)
                    .background(
                        isSelected ? Color.accentColor : Color.accentColor.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text(relationship.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)

                    Text(relationship.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "chevron.right")
                    .font(isSelected ? .title3 : .subheadline.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(.tertiaryLabel))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
            .background(
                wizardCardBackground(isSelected: isSelected)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.55) : Color(.separator).opacity(0.22),
                        lineWidth: isSelected ? 1.8 : 0.8
                    )
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint("탭하면 여행지 선택 단계로 자동 이동합니다")
    }
}

// MARK: - 공통 위저드 카드 배경 헬퍼

private func wizardCardBackground(isSelected: Bool) -> some View {
    RoundedRectangle(cornerRadius: 22, style: .continuous)
        .fill(Color(.secondarySystemGroupedBackground))
        .overlay {
            if isSelected {
                LinearGradient(
                    colors: [
                        Color.accentColor.opacity(0.14),
                        Color.accentColor.opacity(0.05)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
}

// MARK: - 하단 위저드 네비게이션 바 (진행률 게이지 + 뒤로가기 + 조건부 확인 CTA)

struct TravelSetupWizardBottomBar: View {
    let currentStep: TravelSetupStep
    let canGoBack: Bool
    let canAdvanceExistingSelection: Bool
    let showsConfirmButton: Bool
    let isConfirmEnabled: Bool
    let confirmButtonTitle: String
    let isLoadingRoute: Bool
    let onBack: () -> Void
    let onNext: () -> Void
    let onConfirm: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var remainingLabel: String {
        if currentStep.remainingCount == 0 {
            return isConfirmEnabled ? "준비 완료" : "마지막 선택"
        }
        return "\(currentStep.remainingCount)개 남음"
    }

    var body: some View {
        VStack(spacing: 12) {
            // 진행률 게이지 + 남은 단계 표시
            VStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)

                        Text(remainingLabel)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(currentStep.remainingCount == 0 ? Color.accentColor : .secondary)
                            .contentTransition(.numericText())
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 3) {
                        Text("\(currentStep.stepNumber)")
                            .contentTransition(.numericText())
                            .foregroundStyle(.primary)
                        Text("/")
                            .foregroundStyle(.tertiary)
                        Text("\(TravelSetupStep.totalCount)")
                            .foregroundStyle(.secondary)
                    }
                    .font(.footnote.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("총 \(TravelSetupStep.totalCount)단계 중 \(currentStep.stepNumber)단계, \(remainingLabel)")

                GeometryReader { geo in
                    let fillWidth = max(12, geo.size.width * currentStep.progress)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(.tertiarySystemFill))
                            .frame(height: 6)

                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Color.accentColor, Color.accentColor.opacity(0.76)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: fillWidth, height: 6)
                            .animation(
                                reduceMotion
                                    ? .easeOut(duration: 0.16)
                                    : .spring(response: 0.45, dampingFraction: 0.78),
                                value: currentStep
                            )
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: 680)

            // 뒤로가기 및 조건부 확인(직접 입력/선택 완료) 버튼 행
            if canGoBack || showsConfirmButton || canAdvanceExistingSelection {
                HStack(spacing: 10) {
                    if canGoBack {
                        Button(action: onBack) {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.left")
                                    .font(.subheadline.weight(.bold))
                                    .accessibilityHidden(true)
                                Text("뒤로가기")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 50)
                            .background(
                                Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.8)
                            }
                        }
                        .buttonStyle(.tactileSelection)
                        .disabled(isLoadingRoute)
                        .accessibilityLabel("이전 단계로 뒤로가기")
                    }

                    if showsConfirmButton {
                        Button(action: onConfirm) {
                            HStack(spacing: 8) {
                                if isLoadingRoute {
                                    ProgressView()
                                        .tint(.white)
                                        .controlSize(.small)
                                    Text("최적 동선 계산 중...")
                                        .font(.headline)
                                } else {
                                    Text(confirmButtonTitle)
                                        .font(.headline)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                    if isConfirmEnabled {
                                        Image(systemName: "arrow.right")
                                            .font(.subheadline.weight(.bold))
                                            .accessibilityHidden(true)
                                    }
                                }
                            }
                            .foregroundStyle(isConfirmEnabled ? .white : Color(.secondaryLabel))
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .padding(.horizontal, 14)
                            .background(
                                isConfirmEnabled ? Color.accentColor : Color(.tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                        }
                        .buttonStyle(.tactileSelection)
                        .disabled(!isConfirmEnabled || isLoadingRoute)
                    } else if canAdvanceExistingSelection {
                        Spacer(minLength: 4)

                        Button(action: onNext) {
                            HStack(spacing: 5) {
                                Text("다음")
                                    .font(.subheadline.weight(.bold))
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 50)
                            .background(
                                Color.accentColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                        }
                        .buttonStyle(.tactileSelection)
                        .accessibilityLabel("기존 선택 유지하고 다음 단계로 이동")
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .frame(maxWidth: 680)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(.separator).opacity(0.45))
                .frame(height: 0.5)
        }
        .animation(
            reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.78),
            value: currentStep
        )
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

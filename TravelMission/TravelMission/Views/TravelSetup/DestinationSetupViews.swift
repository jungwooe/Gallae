import SwiftUI

// MARK: - 카드 테마 팔레트 (라이트/다크 모두 선명한 트레이딩 카드 비주얼)

struct DestinationCardPalette: Sendable {
    let primaryGradient: [Color]
    let accentGlow: Color
    let badgeTint: Color
    let emblemSymbol: String
    let seriesLabel: String

    func adaptiveBadgeTint(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? accentGlow : badgeTint
    }

    static func resolve(for candidate: DestinationCardCandidate) -> DestinationCardPalette {
        switch candidate.accentTheme {
        case "forestEmerald":
            DestinationCardPalette(
                primaryGradient: [
                    Color(red: 0.06, green: 0.22, blue: 0.19),
                    Color(red: 0.12, green: 0.45, blue: 0.36),
                    Color(red: 0.05, green: 0.14, blue: 0.15)
                ],
                accentGlow: Color(red: 0.24, green: 0.84, blue: 0.65),
                badgeTint: Color(red: 0.14, green: 0.62, blue: 0.48),
                emblemSymbol: "tree.fill",
                seriesLabel: "FOREST EDITION"
            )
        case "sunsetCoral":
            DestinationCardPalette(
                primaryGradient: [
                    Color(red: 0.30, green: 0.12, blue: 0.18),
                    Color(red: 0.62, green: 0.28, blue: 0.26),
                    Color(red: 0.18, green: 0.09, blue: 0.15)
                ],
                accentGlow: Color(red: 1.0, green: 0.56, blue: 0.44),
                badgeTint: Color(red: 0.85, green: 0.36, blue: 0.32),
                emblemSymbol: "leaf.fill",
                seriesLabel: "SUNSET EDITION"
            )
        case "lakeSapphire":
            DestinationCardPalette(
                primaryGradient: [
                    Color(red: 0.07, green: 0.16, blue: 0.32),
                    Color(red: 0.14, green: 0.38, blue: 0.62),
                    Color(red: 0.06, green: 0.12, blue: 0.24)
                ],
                accentGlow: Color(red: 0.40, green: 0.78, blue: 1.0),
                badgeTint: Color(red: 0.20, green: 0.54, blue: 0.88),
                emblemSymbol: "water.waves",
                seriesLabel: "WATERFRONT EDITION"
            )
        case "retroAmber":
            DestinationCardPalette(
                primaryGradient: [
                    Color(red: 0.24, green: 0.14, blue: 0.09),
                    Color(red: 0.54, green: 0.32, blue: 0.16),
                    Color(red: 0.16, green: 0.10, blue: 0.08)
                ],
                accentGlow: Color(red: 1.0, green: 0.76, blue: 0.34),
                badgeTint: Color(red: 0.82, green: 0.50, blue: 0.16),
                emblemSymbol: "moon.stars.fill",
                seriesLabel: "NEWTRO EDITION"
            )
        default:
            DestinationCardPalette(
                primaryGradient: [
                    Color(red: 0.10, green: 0.14, blue: 0.28),
                    Color(red: 0.24, green: 0.30, blue: 0.54),
                    Color(red: 0.08, green: 0.10, blue: 0.20)
                ],
                accentGlow: Color(red: 0.56, green: 0.68, blue: 1.0),
                badgeTint: Color(red: 0.34, green: 0.45, blue: 0.84),
                emblemSymbol: candidate.region.iconName,
                seriesLabel: "HERITAGE EDITION"
            )
        }
    }
}

// MARK: - 공통 실제 사진 백드롭 (Overflow 완전 방지 + 스켈레톤 + 폴백)

private struct DestinationPhotoBackdropView: View {
    let imageURLString: String?
    let palette: DestinationCardPalette
    let showsFailureCaption: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear
            .overlay {
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    let height = max(geo.size.height, 1)

                    ZStack {
                        LinearGradient(
                            colors: palette.primaryGradient,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        if let urlString = imageURLString, let url = URL(string: urlString) {
                            AsyncImage(
                                url: url,
                                transaction: Transaction(
                                    animation: reduceMotion ? nil : .easeInOut(duration: 0.28)
                                )
                            ) { phase in
                                switch phase {
                                case .empty:
                                    DestinationPhotoSkeletonView(
                                        palette: palette,
                                        reduceMotion: reduceMotion
                                    )
                                    .frame(width: width, height: height)

                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: width, height: height)
                                        .clipped()
                                        .transition(.opacity)

                                case .failure:
                                    DestinationPhotoFallbackView(
                                        palette: palette,
                                        showsCaption: showsFailureCaption
                                    )
                                    .frame(width: width, height: height)

                                @unknown default:
                                    DestinationPhotoFallbackView(
                                        palette: palette,
                                        showsCaption: false
                                    )
                                    .frame(width: width, height: height)
                                }
                            }
                            .frame(width: width, height: height)
                            .clipped()
                        } else {
                            DestinationPhotoFallbackView(
                                palette: palette,
                                showsCaption: showsFailureCaption
                            )
                            .frame(width: width, height: height)
                        }
                    }
                    .frame(width: width, height: height)
                    .clipped()
                }
            }
            .clipped()
    }
}

private struct DestinationPhotoSkeletonView: View {
    let palette: DestinationCardPalette
    let reduceMotion: Bool

    @State private var shimmerPhase: CGFloat = -1.0

    var body: some View {
        ZStack {
            LinearGradient(
                colors: palette.primaryGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .opacity(0.92)

            if !reduceMotion {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.white.opacity(0.16), location: 0.45),
                        .init(color: Color.white.opacity(0.28), location: 0.5),
                        .init(color: Color.white.opacity(0.14), location: 0.55),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: UnitPoint(x: shimmerPhase - 0.6, y: 0.0),
                    endPoint: UnitPoint(x: shimmerPhase + 0.6, y: 1.0)
                )
            }

            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .accessibilityHidden(true)

                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 72, height: 6)
            }
            .offset(y: -26)
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            shimmerPhase = -1.0
            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                shimmerPhase = 2.0
            }
        }
    }
}

private struct DestinationPhotoFallbackView: View {
    let palette: DestinationCardPalette
    let showsCaption: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: palette.primaryGradient,
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    palette.accentGlow.opacity(0.28),
                    .clear
                ],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 240
            )

            VStack(spacing: 8) {
                Image(systemName: palette.emblemSymbol)
                    .font(.title.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 58, height: 58)
                    .background(Color.white.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)

                if showsCaption {
                    Text("현장 사진 준비 중")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.28), in: Capsule())
                }
            }
            .offset(y: -30)
        }
    }
}

// MARK: - 5단계: 여행지 선택 뷰 (1화면 1선택 위저드 전용)

struct DestinationSectionView: View {
    let mode: RegionSelectionMode
    let selectedRegion: PilotRegion?
    let dataSourceState: RegionDataSourceState
    let randomCandidates: [DestinationCardCandidate]
    let randomCandidatesDataSource: String
    let isLoadingRandomCandidates: Bool
    let randomRollCount: Int
    @Binding var destinationQuery: String
    let searchMatchedCards: [DestinationCardCandidate]
    let suggestedKeywords: [String]
    let searchGuidanceMessage: String?
    let isSearchingDestination: Bool
    let availableViewportHeight: CGFloat

    let onSelectMode: (RegionSelectionMode) -> Void
    let onShuffleCards: () -> Void
    let onTapCard: (DestinationCardCandidate) -> Void
    let onSearchSubmit: () -> Void
    let onClearQuery: () -> Void
    let onSelectQuickKeyword: (String) -> Void
    let onSelectMatchedCard: (DestinationCardCandidate) -> Void
    let onRefresh: () -> Void

    @Namespace private var modeSegmentNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            modePickerBar

            if mode == .random {
                RandomDestinationCardDeckView(
                    candidates: randomCandidates,
                    selectedRegionSlug: selectedRegion?.slug,
                    isLoading: isLoadingRandomCandidates,
                    rollCount: randomRollCount,
                    availableViewportHeight: availableViewportHeight,
                    onShuffle: onShuffleCards,
                    onTapCard: onTapCard
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
            } else {
                DestinationManualSearchView(
                    query: $destinationQuery,
                    selectedRegion: selectedRegion,
                    matchedCards: searchMatchedCards,
                    suggestedKeywords: suggestedKeywords,
                    guidanceMessage: searchGuidanceMessage,
                    isSearching: isSearchingDestination,
                    onSubmit: onSearchSubmit,
                    onClear: onClearQuery,
                    onSelectQuickKeyword: onSelectQuickKeyword,
                    onSelectMatchedCard: onSelectMatchedCard,
                    onSwitchToRandomMode: { onSelectMode(.random) }
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
            }

            dataSourceStatusRow
        }
    }

    private var modePickerBar: some View {
        HStack(spacing: 4) {
            ForEach(RegionSelectionMode.allCases) { item in
                let isSelected = mode == item
                Button {
                    onSelectMode(item)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item.iconName)
                            .font(.subheadline.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            Color(.separator).opacity(colorScheme == .dark ? 0.40 : 0.16),
                                            lineWidth: 0.7
                                        )
                                }
                                .shadow(
                                    color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06),
                                    radius: 3,
                                    y: 1
                                )
                                .matchedGeometryEffect(id: "destinationModeThumb", in: modeSegmentNamespace)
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
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
    }

    private var dataSourceStatusRow: some View {
        HStack(spacing: 6) {
            switch dataSourceState {
            case .loading:
                ProgressView()
                    .controlSize(.mini)
                Text("추천 여행지를 불러오는 중...")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            case .liveAPI:
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text(liveSourceLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            case .fallbackSeed, .idle:
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(fallbackSourceLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .contentTransition(.opacity)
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
        .padding(.horizontal, 4)
    }

    private var liveSourceLabel: String {
        switch randomCandidatesDataSource {
        case "supabase_db":
            "실시간 추천 여행지 반영됨"
        case "hybrid_db_seed":
            "맞춤 큐레이션 여행지 반영됨"
        default:
            "맞춤 추천 여행지 준비 완료"
        }
    }

    private var fallbackSourceLabel: String {
        #if DEBUG
        if randomCandidatesDataSource == "debug_mock_fallback" {
            return "엄선된 큐레이션 여행지"
        }
        #endif
        return "큐레이션 여행지 · 오프라인 지원"
    }
}

// MARK: - A. 사용자 설정 모드 (목적지 직접 입력 & 실제 사진 썸네일 매칭 UI)

private struct DestinationManualSearchView: View {
    @Binding var query: String
    let selectedRegion: PilotRegion?
    let matchedCards: [DestinationCardCandidate]
    let suggestedKeywords: [String]
    let guidanceMessage: String?
    let isSearching: Bool

    let onSubmit: () -> Void
    let onClear: () -> Void
    let onSelectQuickKeyword: (String) -> Void
    let onSelectMatchedCard: (DestinationCardCandidate) -> Void
    let onSwitchToRandomMode: () -> Void

    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isSearchFieldFocused ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)

                TextField(
                    "목적지 입력 (예: 성수, 강남, 용인, 수원, 가평)",
                    text: $query
                )
                .font(.body)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isSearchFieldFocused)
                .onSubmit(onSubmit)

                if isSearching {
                    ProgressView()
                        .controlSize(.mini)
                } else if !query.isEmpty {
                    Button(action: onClear) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("검색어 지우기")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isSearchFieldFocused ? Color.accentColor.opacity(0.65) : Color(.separator).opacity(0.35),
                        lineWidth: isSearchFieldFocused ? 1.6 : 0.8
                    )
            }
            .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.78), value: isSearchFieldFocused)

            // 빠른 선택 추천 키워드 칩
            VStack(alignment: .leading, spacing: 10) {
                Text("빠른 추천 키워드")
                    .font(.caption.weight(.semibold).smallCaps())
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestedKeywords, id: \.self) { keyword in
                            let isCurrentMatch = selectedRegion?.name == keyword
                            Button {
                                isSearchFieldFocused = false
                                onSelectQuickKeyword(keyword)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isCurrentMatch ? "checkmark.circle.fill" : "mappin.and.ellipse")
                                        .font(.caption.weight(.semibold))
                                        .accessibilityHidden(true)
                                    Text(keyword)
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(isCurrentMatch ? .white : .primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(
                                    isCurrentMatch ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                                    in: Capsule()
                                )
                            }
                            .buttonStyle(.tactileSelection)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            // 입력 결과 영역
            if !matchedCards.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("매칭된 여행지")
                        .font(.caption.weight(.semibold).smallCaps())
                        .foregroundStyle(.secondary)

                    ForEach(matchedCards) { candidate in
                        MatchedDestinationResultCard(
                            candidate: candidate,
                            isSelected: selectedRegion?.slug == candidate.region.slug,
                            onSelect: {
                                isSearchFieldFocused = false
                                onSelectMatchedCard(candidate)
                            }
                        )
                    }
                }
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            } else if let guidanceMessage, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ContentUnavailableView {
                    Label("일치하는 여행지가 없어요", systemImage: "magnifyingglass")
                        .font(.headline.weight(.bold))
                } description: {
                    Text(guidanceMessage)
                        .font(.footnote)
                } actions: {
                    HStack(spacing: 10) {
                        Button(action: onClear) {
                            Label("검색어 지우기", systemImage: "xmark.circle")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                        }
                        .buttonStyle(.tactileSelection)

                        Button(action: onSwitchToRandomMode) {
                            Label("랜덤 추천 보기", systemImage: "sparkles")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(Color.accentColor, in: Capsule())
                        }
                        .buttonStyle(.tactileSelection)
                    }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .transition(.opacity)
            } else if let selectedRegion {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("선택된 목적지 · \(selectedRegion.name)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text(selectedRegion.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color.accentColor.opacity(0.11),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
            }
        }
    }
}

private struct MatchedDestinationResultCard: View {
    let candidate: DestinationCardCandidate
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = DestinationCardPalette.resolve(for: candidate)
        let adaptiveTint = palette.adaptiveBadgeTint(for: colorScheme)

        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 13) {
                    // 모든 지역 검색 결과를 동일한 실제 사진 썸네일로 통일 (고정 프레임 + 클리핑)
                    DestinationPhotoBackdropView(
                        imageURLString: candidate.resolvedHeroImageURL,
                        palette: palette,
                        showsFailureCaption: false
                    )
                    .frame(width: 66, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(candidate.region.name)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)

                            Text("스팟 \(candidate.estimatedSpotCount)곳")
                                .font(.caption2.weight(.semibold))
                                .fontDesign(.rounded)
                                .monospacedDigit()
                                .foregroundStyle(adaptiveTint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(adaptiveTint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        Text(candidate.region.districtSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Text(candidate.tagline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }

                if !candidate.previewSpots.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(candidate.previewSpots.prefix(3)) { spot in
                            Text(spot.name)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isSelected ? Color.accentColor.opacity(0.11) : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.50) : Color(.separator).opacity(0.22), lineWidth: isSelected ? 1.6 : 0.8)
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - B. 랜덤 추천 모드 (규격 통일 대형 실사 3D 카드 덱)

private struct RandomDestinationCardDeckView: View {
    let candidates: [DestinationCardCandidate]
    let selectedRegionSlug: String?
    let isLoading: Bool
    let rollCount: Int
    let availableViewportHeight: CGFloat
    let onShuffle: () -> Void
    let onTapCard: (DestinationCardCandidate) -> Void

    @State private var activeCardID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let haptics = HapticsManager.shared

    private let cardAspectRatio: CGFloat = 2.5 / 3.5

    var body: some View {
        // 모든 지역 카드가 어떤 화면/이미지에서도 동일한 규격으로 유지되도록 높이를 먼저 안전 계산
        let deckHeight = min(max(availableViewportHeight * 0.56, 376), 468)

        VStack(alignment: .leading, spacing: 14) {
            // 상단 덱 컨트롤 바
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("MYSTERY DECK · 3 PICKS")
                        .font(.caption2.weight(.bold))
                        .fontDesign(.monospaced)
                        .foregroundStyle(Color.accentColor)

                    Text("카드를 옆으로 넘기거나 탭해 3D로 확인해 보세요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Button(action: onShuffle) {
                    HStack(spacing: 5) {
                        if isLoading {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.bold))
                                .symbolEffect(.bounce, value: rollCount)
                                .accessibilityHidden(true)
                        }
                        Text("다시 뽑기")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.tactileSelection)
                .disabled(isLoading)
            }

            // 가로 스크롤 트레이딩 카드 덱 (모든 카드 동일 고정 폭·높이 + Overflow 원천 차단)
            if candidates.isEmpty && !isLoading {
                ContentUnavailableView {
                    Label("추천 여행지 카드를 불러오지 못했어요", systemImage: "sparkles.rectangle.stack")
                        .font(.headline.weight(.bold))
                } description: {
                    Text("인기 여행지 카드를 다시 뽑아보세요.")
                        .font(.footnote)
                } actions: {
                    Button(action: onShuffle) {
                        Label("여행지 다시 뽑기", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color.accentColor, in: Capsule())
                    }
                    .buttonStyle(.tactileSelection)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 280)
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
            } else {
            GeometryReader { geo in
                let maxCardHeight = max(310, geo.size.height - 24)
                let widthFromScreen = max(230, geo.size.width * 0.78)
                let widthFromHeight = maxCardHeight * cardAspectRatio
                let cardWidth = min(widthFromScreen, widthFromHeight, 316)
                let cardHeight = cardWidth / cardAspectRatio
                let sideInset = max(18, (geo.size.width - cardWidth) / 2)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                        ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                            let palette = DestinationCardPalette.resolve(for: candidate)
                            let isChosen = selectedRegionSlug == candidate.region.slug
                            let isReduceMotion = reduceMotion

                            FlippableDetailCardView(
                                isFlipped: .constant(false),
                                glowColor: palette.accentGlow,
                                expandedScale: 1.0,
                                showsDimmingBackdrop: false,
                                enablesInteractiveTilt: true,
                                isInsideHorizontalScroll: true,
                                onTapFlipRequest: {
                                    onTapCard(candidate)
                                }
                            ) {
                                DestinationCardFrontFace(
                                    candidate: candidate,
                                    cardIndex: index + 1,
                                    palette: palette,
                                    isSelected: isChosen
                                )
                            } back: {
                                EmptyView()
                            }
                            .frame(width: cardWidth, height: cardHeight)
                            .id(candidate.id)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(phase.isIdentity ? 1.0 : 0.91)
                                    .opacity(phase.isIdentity ? 1.0 : 0.80)
                                    .rotation3DEffect(
                                        .degrees(isReduceMotion ? 0 : phase.value * -8.5),
                                        axis: (x: 0, y: 1, z: 0),
                                        perspective: 0.65
                                    )
                                    .offset(y: phase.isIdentity ? 0 : 8)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(candidate.region.name) 추천 카드, \(candidate.tagline)")
                            .accessibilityHint("탭하면 카드가 3D로 뒤집히며 상세 여행 정보를 확인할 수 있습니다")
                            .accessibilityAddTraits(.isButton)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(minHeight: geo.size.height)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $activeCardID)
                .contentMargins(.horizontal, sideInset, for: .scrollContent)
                .onChange(of: activeCardID) { oldValue, newValue in
                    guard oldValue != nil, newValue != nil, oldValue != newValue else { return }
                    haptics.playSelectionTick()
                }
                .onAppear {
                    if activeCardID == nil {
                        activeCardID = candidates.first?.id
                    }
                }
                .onChange(of: candidates.map(\.id)) { _, newIDs in
                    if let first = newIDs.first {
                        activeCardID = first
                    }
                }
            }
            .frame(height: deckHeight)
            .padding(.horizontal, -18) // 좌우 피킹 공간 확보 (중앙 카드는 sideInset >= 18pt 안전 여백 보장)

            // 가변 폭 캡슐 페이지 인디케이터
            HStack {
                Spacer()
                HStack(spacing: 7) {
                    ForEach(candidates) { candidate in
                        let isActive = (activeCardID ?? candidates.first?.id) == candidate.id
                        Capsule()
                            .fill(isActive ? Color.accentColor : Color(.tertiaryLabel))
                            .frame(width: isActive ? 24 : 7, height: 7)
                    }
                }
                .animation(
                    reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.72),
                    value: activeCardID
                )
                Spacer()
            }
            .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - 카드 앞면 (모든 지역 100% 실제 사진 풀블리드 + 엄격한 클리핑)

struct DestinationCardFrontFace: View {
    let candidate: DestinationCardCandidate
    let cardIndex: Int
    let palette: DestinationCardPalette
    let isSelected: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 모든 지역 카드가 동일한 풀블리드 실제 여행지 사진 + 스켈레톤/폴백 처리
            DestinationPhotoBackdropView(
                imageURLString: candidate.resolvedHeroImageURL,
                palette: palette,
                showsFailureCaption: true
            )

            // 상·하단 가독성 그라데이션 스크림 (사진 디테일은 살리고 텍스트 대비는 명확하게 유지)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.42), location: 0.0),
                    .init(color: .black.opacity(0.06), location: 0.30),
                    .init(color: .black.opacity(0.18), location: 0.52),
                    .init(color: .black.opacity(0.76), location: 0.78),
                    .init(color: .black.opacity(0.92), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 11) {
                // 상단 카드 넘버 & 에디션 배지
                HStack(alignment: .center) {
                    HStack(spacing: 5) {
                        Text(String(format: "NO.%02d", cardIndex))
                            .font(.caption2.weight(.bold))
                            .fontDesign(.monospaced)
                        Text("·")
                            .opacity(0.65)
                        Text(palette.seriesLabel)
                            .font(.caption2.weight(.bold))
                            .fontDesign(.monospaced)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.white.opacity(0.94))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(Color.black.opacity(0.42), in: Capsule())

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title3)
                            .foregroundStyle(palette.accentGlow)
                            .accessibilityLabel("현재 선택된 여행지")
                    } else {
                        Image(systemName: "sparkles")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.accentGlow)
                            .accessibilityHidden(true)
                    }
                }

                Spacer(minLength: 12)

                // 하단 타이틀 & 한 줄 요약
                VStack(alignment: .leading, spacing: 6) {
                    Text(candidate.region.city)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accentGlow)
                        .lineLimit(1)

                    Text(candidate.region.name)
                        .font(.title.weight(.bold))
                        .fontDesign(.serif)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.76)

                    Text(candidate.tagline)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 예상 코스·미션 수치 필
                HStack(spacing: 8) {
                    frontStatChip(icon: "mappin.circle.fill", text: "스팟 \(candidate.estimatedSpotCount)")
                    frontStatChip(icon: "camera.aperture", text: "미션 \(candidate.estimatedMissionCount)")
                }

                // 인터랙션 힌트
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption2.weight(.bold))
                        .accessibilityHidden(true)
                    Text("탭해서 3D 뒤집기 · 드래그로 틸트")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.94))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(Color.white.opacity(0.18), in: Capsule())
                .padding(.top, 2)
            }
            .padding(18)
        }
        .clipped()
    }

    private func frontStatChip(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2)
                .foregroundStyle(palette.accentGlow)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Color.black.opacity(0.42), in: Capsule())
    }
}

// MARK: - 카드 뒷면 (실제 사진 헤더 배너 + 상세 정보 + 대표 스팟 3곳 + CTA)

struct DestinationCardBackFace: View {
    let candidate: DestinationCardCandidate
    let palette: DestinationCardPalette
    let isCreatingCourse: Bool
    let onClose: () -> Void
    let onCreateCourse: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var adaptiveTint: Color {
        palette.adaptiveBadgeTint(for: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 상단 리빌 헤더 배너 (실제 사진 + 어두운 스크림으로 앞면과 일관된 톤 유지)
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .bottomLeading) {
                    DestinationPhotoBackdropView(
                        imageURLString: candidate.resolvedHeroImageURL,
                        palette: palette,
                        showsFailureCaption: false
                    )

                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.32),
                            Color.black.opacity(0.78)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(palette.seriesLabel)
                                .font(.caption2.weight(.bold))
                                .fontDesign(.monospaced)
                                .foregroundStyle(palette.accentGlow)

                            Text(candidate.region.name)
                                .font(.title3.weight(.bold))
                                .fontDesign(.serif)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }

                        Spacer(minLength: 32)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .frame(height: 82)
                .clipped()

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(10)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("카드 닫기")
            }

            // 상세 콘텐츠 영역
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    if !candidate.region.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(candidate.region.tags.prefix(4), id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(adaptiveTint)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(adaptiveTint.opacity(colorScheme == .dark ? 0.18 : 0.12), in: Capsule())
                                }
                            }
                        }
                    }

                    Text(candidate.recommendationReason)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        detailMetaRow(
                            icon: "clock.fill",
                            text: "\(candidate.estimatedDurationLabel) · 미션 \(candidate.estimatedMissionCount)개",
                            tint: adaptiveTint
                        )
                        detailMetaRow(
                            icon: "figure.walk.motion",
                            text: candidate.transportFitLabel,
                            tint: adaptiveTint
                        )
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color(.tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )

                    VStack(alignment: .leading, spacing: 7) {
                        Text("핵심 스팟 미리보기")
                            .font(.caption2.weight(.bold).smallCaps())
                            .foregroundStyle(.secondary)

                        ForEach(candidate.previewSpots.prefix(3)) { spot in
                            HStack(spacing: 9) {
                                Image(systemName: spot.categoryIconName)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(adaptiveTint)
                                    .frame(width: 24, height: 24)
                                    .background(adaptiveTint.opacity(colorScheme == .dark ? 0.18 : 0.13), in: Circle())
                                    .accessibilityHidden(true)

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 4) {
                                        Text(spot.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        Text(spot.categoryLabel)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }

                                    Text(spot.signature)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }

            // 하단 메인 CTA 버튼 ([이 여행지로 코스 만들기])
            VStack(spacing: 6) {
                Button(action: onCreateCourse) {
                    HStack(spacing: 6) {
                        if isCreatingCourse {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                            Text("코스 생성 중...")
                                .font(.subheadline.weight(.bold))
                        } else {
                            Text("이 여행지로 코스 만들기")
                                .font(.subheadline.weight(.bold))
                            Image(systemName: "arrow.right")
                                .font(.caption.weight(.bold))
                                .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(
                        LinearGradient(
                            colors: [
                                palette.badgeTint,
                                palette.primaryGradient.first ?? palette.badgeTint
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                }
                .buttonStyle(.tactileSelection)
                .disabled(isCreatingCourse)

                Text("카드를 드래그하면 홀로그램 틸트를 확인할 수 있어요")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 13)
            .background(
                colorScheme == .dark
                    ? Color(.secondarySystemGroupedBackground)
                    : Color(.systemBackground)
            )
        }
        .background(
            colorScheme == .dark
                ? Color(.secondarySystemGroupedBackground)
                : Color(.systemBackground)
        )
    }

    private func detailMetaRow(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
    }
}

// MARK: - 전체 화면 딤 & 3D 플립 확대 오버레이 (화면 안전 영역 엄격 준수)

struct ExpandedDestinationCardOverlay: View {
    let candidate: DestinationCardCandidate
    let cardIndex: Int
    let isCreatingCourse: Bool
    let onDismissComplete: () -> Void
    let onCreateCourse: (DestinationCardCandidate) -> Void

    @State private var isFlipped: Bool = false
    @State private var isPresentedScale: Bool = false
    @State private var isDismissing: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared
    private let flipSpring: Animation = .spring(response: 0.6, dampingFraction: 0.75)
    private let cardAspectRatio: CGFloat = 2.5 / 3.5

    var body: some View {
        let palette = DestinationCardPalette.resolve(for: candidate)

        GeometryReader { geo in
            let maxW = max(240, geo.size.width - 40)
            let maxH = max(340, geo.size.height - 96)
            let expandedWidth = min(maxW, maxH * cardAspectRatio, 352)
            let expandedHeight = expandedWidth / cardAspectRatio

            ZStack {
                Color.black
                    .opacity(isPresentedScale ? (colorScheme == .dark ? 0.74 : 0.56) : 0.0)
                    .ignoresSafeArea()
                    .onTapGesture {
                        dismissAnimated()
                    }
                    .accessibilityLabel("확대 카드 닫기")
                    .accessibilityAddTraits(.isButton)

                FlippableDetailCardView(
                    isFlipped: $isFlipped,
                    glowColor: palette.accentGlow,
                    expandedScale: 1.0,
                    showsDimmingBackdrop: false,
                    enablesInteractiveTilt: true,
                    isInsideHorizontalScroll: false,
                    onTapFlipRequest: {
                        dismissAnimated()
                    }
                ) {
                    DestinationCardFrontFace(
                        candidate: candidate,
                        cardIndex: cardIndex,
                        palette: palette,
                        isSelected: false
                    )
                } back: {
                    DestinationCardBackFace(
                        candidate: candidate,
                        palette: palette,
                        isCreatingCourse: isCreatingCourse,
                        onClose: {
                            dismissAnimated()
                        },
                        onCreateCourse: {
                            onCreateCourse(candidate)
                        }
                    )
                }
                .frame(width: expandedWidth, height: expandedHeight)
                .scaleEffect(isPresentedScale ? 1.0 : 0.77)
                .opacity(isPresentedScale ? 1.0 : 0.45)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            triggerRevealAnimation()
        }
    }

    private func triggerRevealAnimation() {
        haptics.playCardFlipStart()
        let anim: Animation = reduceMotion ? .easeInOut(duration: 0.25) : flipSpring
        withAnimation(anim) {
            isPresentedScale = true
            isFlipped = true
        } completion: {
            haptics.playCardFlipRevealComplete()
        }
    }

    private func dismissAnimated() {
        guard !isDismissing, !isCreatingCourse else { return }
        isDismissing = true
        haptics.playCardFlipDismiss()

        let anim: Animation = reduceMotion ? .easeOut(duration: 0.2) : flipSpring
        withAnimation(anim) {
            isFlipped = false
            isPresentedScale = false
        } completion: {
            onDismissComplete()
        }
    }
}

// MARK: - Preview (자체 Mock 데이터)

#Preview("랜덤 실사 3D 카드 덱") {
    struct DeckPreviewHost: View {
        @State private var query = ""
        @State private var focused: DestinationCardCandidate?

        #if DEBUG
        private let cards = DestinationCardCandidate.debugMockCards
        #else
        private let cards = DestinationCardCandidate.fallbackDeck()
        #endif

        var body: some View {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                ScrollView {
                    DestinationSectionView(
                        mode: .random,
                        selectedRegion: nil,
                        dataSourceState: .fallbackSeed,
                        randomCandidates: cards,
                        randomCandidatesDataSource: "debug_mock_fallback",
                        isLoadingRandomCandidates: false,
                        randomRollCount: 0,
                        destinationQuery: $query,
                        searchMatchedCards: [],
                        suggestedKeywords: PilotRegion.fallbackSeedRegions.map(\.name),
                        searchGuidanceMessage: nil,
                        isSearchingDestination: false,
                        availableViewportHeight: 740,
                        onSelectMode: { _ in },
                        onShuffleCards: {},
                        onTapCard: { focused = $0 },
                        onSearchSubmit: {},
                        onClearQuery: {},
                        onSelectQuickKeyword: { _ in },
                        onSelectMatchedCard: { _ in },
                        onRefresh: {}
                    )
                    .padding(18)
                }

                if let focused {
                    ExpandedDestinationCardOverlay(
                        candidate: focused,
                        cardIndex: 1,
                        isCreatingCourse: false,
                        onDismissComplete: { self.focused = nil },
                        onCreateCourse: { _ in self.focused = nil }
                    )
                }
            }
        }
    }

    return DeckPreviewHost()
}

#Preview("목적지 직접 입력 (다크)") {
    struct ManualPreviewHost: View {
        @State private var query = "성수"
        private let matched = [
            DestinationCardCandidate.fallbackCandidate(for: PilotRegion.fallbackSeedRegions[1])
        ]

        var body: some View {
            ScrollView {
                DestinationSectionView(
                    mode: .manual,
                    selectedRegion: PilotRegion.fallbackSeedRegions[1],
                    dataSourceState: .liveAPI,
                    randomCandidates: [],
                    randomCandidatesDataSource: "supabase_db",
                    isLoadingRandomCandidates: false,
                    randomRollCount: 0,
                    destinationQuery: $query,
                    searchMatchedCards: matched,
                    suggestedKeywords: PilotRegion.fallbackSeedRegions.map(\.name),
                    searchGuidanceMessage: nil,
                    isSearchingDestination: false,
                    availableViewportHeight: 740,
                    onSelectMode: { _ in },
                    onShuffleCards: {},
                    onTapCard: { _ in },
                    onSearchSubmit: {},
                    onClearQuery: { query = "" },
                    onSelectQuickKeyword: { query = $0 },
                    onSelectMatchedCard: { _ in },
                    onRefresh: {}
                )
                .padding(18)
            }
            .background(Color(.systemGroupedBackground))
            .preferredColorScheme(.dark)
        }
    }

    return ManualPreviewHost()
}

import SwiftUI

// MARK: - Model

enum OnboardingPage: Int, CaseIterable, Identifiable, Hashable, Sendable {
    case discover = 0
    case liveMission = 1
    case memoryArchive = 2

    var id: Int { rawValue }

    var stepLabel: String {
        switch self {
        case .discover: "01 · DISCOVER & ROUTE"
        case .liveMission: "02 · REALTIME MISSION"
        case .memoryArchive: "03 · RECAP & JOURNAL"
        }
    }

    var title: String {
        switch self {
        case .discover: "랜덤 여행지 추천과\n최적의 서울 동선"
        case .liveMission: "동행자와 함께하는\n실시간 사진 미션"
        case .memoryArchive: "자동 추억 리캡과\n나만의 여행 기록함"
        }
    }

    var description: String {
        switch self {
        case .discover:
            "서촌·성수·연남·잠실·익선동 5개 서울 권역을 3D 카드로 뽑고, 이동수단과 일정에 맞춘 최적 코스를 바로 받아보세요."
        case .liveMission:
            "QR·6자리 코드·링크로 동행자 방에 합류해 현장 GPS 확인과 AI 사진 인증으로 미션을 함께 실시간 완주해요."
        case .memoryArchive:
            "인증 사진이 음악과 트랜지션이 담긴 세로 HD MP4 영상으로 완성되고, 내 여행 기록함에 일기장처럼 보관돼요."
        }
    }

    var primarySymbol: String {
        switch self {
        case .discover: "map.fill"
        case .liveMission: "camera.viewfinder"
        case .memoryArchive: "film.stack.fill"
        }
    }

    var highlights: [(icon: String, text: String)] {
        switch self {
        case .discover:
            [
                ("sparkles", "서울 5개 핵심 권역 3D 카드 랜덤 추천"),
                ("point.topleft.down.curvedto.point.bottomright.up", "도보·대중교통·자동차 맞춤 동선 최적화")
            ]
        case .liveMission:
            [
                ("qrcode", "QR·6자리 코드·초대 링크로 간편 합류"),
                ("antenna.radiowaves.left.and.right", "동행자 전원 실시간 미션 달성 동기화")
            ]
        case .memoryArchive:
            [
                ("music.note.tv.fill", "BGM·트랜지션이 담긴 MP4 추억 리캡"),
                ("book.pages.fill", "코스·사진·영상을 한눈에 여는 기록함")
            ]
        }
    }

    func accentColor(for colorScheme: ColorScheme) -> Color {
        switch self {
        case .discover:
            colorScheme == .dark
                ? Color(red: 0.42, green: 0.68, blue: 1.0)
                : Color(red: 0.14, green: 0.44, blue: 0.88)
        case .liveMission:
            colorScheme == .dark
                ? Color(red: 0.34, green: 0.86, blue: 0.74)
                : Color(red: 0.08, green: 0.56, blue: 0.48)
        case .memoryArchive:
            colorScheme == .dark
                ? Color(red: 1.0, green: 0.68, blue: 0.44)
                : Color(red: 0.84, green: 0.42, blue: 0.16)
        }
    }
}

// MARK: - Main View

struct OnboardingView: View {
    let onComplete: () -> Void

    @State private var currentPage: OnboardingPage = .discover
    @State private var appeared = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared
    private let pageSpring: Animation = .spring(response: 0.42, dampingFraction: 0.78)
    private let uiPopSpring: Animation = .spring(response: 0.35, dampingFraction: 0.65)

    private var isLastPage: Bool {
        currentPage == .memoryArchive
    }

    private var activeAccent: Color {
        currentPage.accentColor(for: colorScheme)
    }

    var body: some View {
        ZStack {
            // Adaptive atmospheric background wash
            Color(.systemBackground)
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    activeAccent.opacity(colorScheme == .dark ? 0.22 : 0.14),
                    activeAccent.opacity(colorScheme == .dark ? 0.05 : 0.03),
                    .clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 440
            )
            .ignoresSafeArea()
            .animation(reduceMotion ? .easeOut(duration: 0.2) : pageSpring, value: currentPage)

            VStack(spacing: 0) {
                topBar
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 4)

                TabView(selection: $currentPage) {
                    ForEach(OnboardingPage.allCases) { page in
                        OnboardingPageContentView(
                            page: page,
                            isActive: currentPage == page,
                            appeared: appeared
                        )
                        .tag(page)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: currentPage) { oldValue, newValue in
                    guard oldValue != newValue else { return }
                    haptics.playSelectionTick()
                }

                bottomControls
                    .padding(.horizontal, 22)
                    .padding(.top, 10)
                    .padding(.bottom, 22)
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            appeared = true
        }
    }

    // MARK: - Subviews

    private var topBar: some View {
        HStack {
            HStack(spacing: 7) {
                Image(systemName: "location.viewfinder")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(activeAccent)
                    .accessibilityHidden(true)

                Text("GALLAE")
                    .font(.caption.weight(.bold))
                    .fontDesign(.monospaced)
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("건너뛰기") {
                completeOnboarding()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground), in: Capsule())
            .buttonStyle(.tactileSelection)
            .opacity(isLastPage ? 0 : 1)
            .disabled(isLastPage)
            .accessibilityLabel("온보딩 건너뛰기")
            .accessibilityHidden(isLastPage)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.14) : uiPopSpring, value: isLastPage)
    }

    private var bottomControls: some View {
        VStack(spacing: 20) {
            // Animated variable-width capsule page indicator
            HStack(spacing: 8) {
                ForEach(OnboardingPage.allCases) { page in
                    let isSelected = currentPage == page
                    Button {
                        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : pageSpring) {
                            currentPage = page
                        }
                    } label: {
                        Capsule()
                            .fill(isSelected ? activeAccent : Color(.tertiaryLabel))
                            .frame(width: isSelected ? 28 : 8, height: 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(page.rawValue + 1)번째 소개 페이지")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.16) : pageSpring, value: currentPage)

            // Primary CTA ([다음] -> [시작하기])
            Button {
                if isLastPage {
                    completeOnboarding()
                } else if let nextPage = OnboardingPage(rawValue: currentPage.rawValue + 1) {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.18) : pageSpring) {
                        currentPage = nextPage
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(isLastPage ? "시작하기" : "다음")
                        .font(.headline.weight(.bold))
                        .contentTransition(.interpolate)

                    Image(systemName: isLastPage ? "sparkles" : "arrow.right")
                        .font(.subheadline.weight(.bold))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    LinearGradient(
                        colors: [activeAccent, activeAccent.opacity(0.84)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)
            .accessibilityLabel(isLastPage ? "Gallae 시작하기" : "다음 온보딩 페이지로 이동")
        }
    }

    // MARK: - Actions

    private func completeOnboarding() {
        haptics.playSuccessConfirm()
        onComplete()
    }
}

// MARK: - Individual Onboarding Page View

private struct OnboardingPageContentView: View {
    let page: OnboardingPage
    let isActive: Bool
    let appeared: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let accent = page.accentColor(for: colorScheme)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 26) {
                OnboardingHeroIllustration(
                    page: page,
                    accent: accent,
                    isActive: isActive
                )
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared ? 1.0 : 0.94)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.18)
                        : .spring(response: 0.52, dampingFraction: 0.80).delay(0.05),
                    value: appeared
                )

                VStack(spacing: 12) {
                    Text(page.stepLabel)
                        .font(.caption.weight(.bold))
                        .fontDesign(.monospaced)
                        .foregroundStyle(accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(accent.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())

                    Text(page.title)
                        .font(.title.weight(.bold))
                        .fontDesign(.serif)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(page.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 14)
                .animation(
                    reduceMotion
                        ? .easeOut(duration: 0.18)
                        : .spring(response: 0.50, dampingFraction: 0.82).delay(0.11),
                    value: appeared
                )

                VStack(spacing: 10) {
                    ForEach(Array(page.highlights.enumerated()), id: \.offset) { index, item in
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .frame(width: 34, height: 34)
                                .background(
                                    accent.opacity(colorScheme == .dark ? 0.18 : 0.12),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .accessibilityHidden(true)

                            Text(item.text)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(
                            Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color(.separator).opacity(0.28), lineWidth: 0.7)
                        }
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(
                            reduceMotion
                                ? .easeOut(duration: 0.16)
                                : .spring(response: 0.50, dampingFraction: 0.82)
                                    .delay(0.16 + Double(index) * 0.06),
                            value: appeared
                        )
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 16)
        }
    }
}

// MARK: - Editorial Hero Artwork per Onboarding Page

private struct OnboardingHeroIllustration: View {
    let page: OnboardingPage
    let accent: Color
    let isActive: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Layered atmospheric orb + concentric route rings
            Circle()
                .strokeBorder(accent.opacity(colorScheme == .dark ? 0.22 : 0.16), lineWidth: 1.2)
                .frame(width: 224, height: 224)

            Circle()
                .strokeBorder(
                    accent.opacity(colorScheme == .dark ? 0.30 : 0.22),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 7])
                )
                .frame(width: 176, height: 176)

            RoundedRectangle(cornerRadius: 32, style: .continuous)
                .fill(Color(.secondarySystemBackground))
                .frame(width: 152, height: 152)
                .overlay {
                    LinearGradient(
                        colors: [
                            accent.opacity(colorScheme == .dark ? 0.26 : 0.16),
                            accent.opacity(0.03)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .strokeBorder(accent.opacity(0.32), lineWidth: 1.2)
                }
                .shadow(
                    color: accent.opacity(colorScheme == .dark ? 0.22 : 0.14),
                    radius: 18,
                    y: 8
                )

            Image(systemName: page.primarySymbol)
                .font(.system(size: 56, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accent)
                .symbolEffect(.bounce, value: isActive && !reduceMotion)
                .accessibilityHidden(true)

            // Floating contextual satellite badges
            satelliteBadges
        }
        .frame(height: 236)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var satelliteBadges: some View {
        switch page {
        case .discover:
            floatingPill(icon: "sparkles", label: "서촌 · 성수 · 연남", accent: accent)
                .offset(x: 68, y: -76)
            floatingPill(icon: "tram.fill", label: "최적 동선", accent: accent)
                .offset(x: -74, y: 72)

        case .liveMission:
            floatingPill(icon: "location.fill", label: "GPS 150m", accent: accent)
                .offset(x: -74, y: -74)
            floatingPill(icon: "checkmark.seal.fill", label: "AI 인증 통과", accent: .green)
                .offset(x: 68, y: 74)

        case .memoryArchive:
            floatingPill(icon: "music.note", label: "MP4 리캡", accent: accent)
                .offset(x: 74, y: -74)
            floatingPill(icon: "book.pages.fill", label: "내 기록함", accent: accent)
                .offset(x: -72, y: 74)
        }
    }

    private func floatingPill(icon: String, label: String, accent: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
                .foregroundStyle(accent)
            Text(label)
                .font(.caption2.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Color(.tertiarySystemBackground), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color(.separator).opacity(0.32), lineWidth: 0.8)
        }
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08),
            radius: 8,
            y: 4
        )
        .accessibilityHidden(true)
    }
}

// MARK: - Previews

#Preview("온보딩 (라이트)") {
    OnboardingView(onComplete: {})
}

#Preview("온보딩 (다크)") {
    OnboardingView(onComplete: {})
        .preferredColorScheme(.dark)
}

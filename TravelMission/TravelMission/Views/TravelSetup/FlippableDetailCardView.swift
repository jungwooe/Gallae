import SwiftUI

// MARK: - 3D 플립 & 확대 카드 컴포넌트 (Pokémon TCG Pocket 감성, 순수 SwiftUI)

/// 세로형 트레이딩 카드(`2.5 : 3.5`)에 홀로그램 광택, 터치 드래그 기반 3D 틸트,
/// 탭 시 180° 3D 반 바퀴 플립 + 확대 + 딤 배경 + 보상 글로우 + 2단계 햅틱을 제공하는 제네릭 컴포넌트.
struct FlippableDetailCardView<Front: View, Back: View>: View {
    @Binding var isFlipped: Bool
    let glowColor: Color
    let expandedScale: CGFloat
    let showsDimmingBackdrop: Bool
    let enablesInteractiveTilt: Bool
    let isInsideHorizontalScroll: Bool
    let onTapFlipRequest: (() -> Void)?
    @ViewBuilder let front: () -> Front
    @ViewBuilder let back: () -> Back

    // MARK: - Tokens
    private let cardCornerRadius: CGFloat = 22
    private let flipSpring: Animation = .spring(response: 0.6, dampingFraction: 0.75)
    private let tiltSettleSpring: Animation = .spring(response: 0.44, dampingFraction: 0.64)

    // MARK: - State
    @State private var tiltX: Double = 0
    @State private var tiltY: Double = 0
    @State private var dragProgress: CGSize = .zero
    @State private var isPressingCard: Bool = false
    @State private var didFireTouchHaptic: Bool = false
    @State private var ambientShimmerPhase: CGFloat = -0.35

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    init(
        isFlipped: Binding<Bool>,
        glowColor: Color = .accentColor,
        expandedScale: CGFloat = 1.28,
        showsDimmingBackdrop: Bool = true,
        enablesInteractiveTilt: Bool = true,
        isInsideHorizontalScroll: Bool = false,
        onTapFlipRequest: (() -> Void)? = nil,
        @ViewBuilder front: @escaping () -> Front,
        @ViewBuilder back: @escaping () -> Back
    ) {
        _isFlipped = isFlipped
        self.glowColor = glowColor
        self.expandedScale = expandedScale
        self.showsDimmingBackdrop = showsDimmingBackdrop
        self.enablesInteractiveTilt = enablesInteractiveTilt
        self.isInsideHorizontalScroll = isInsideHorizontalScroll
        self.onTapFlipRequest = onTapFlipRequest
        self.front = front
        self.back = back
    }

    // MARK: - Body
    var body: some View {
        ZStack {
            if showsDimmingBackdrop && isFlipped {
                Color.black
                    .opacity(colorScheme == .dark ? 0.68 : 0.52)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture {
                        performFlip(to: false)
                    }
                    .accessibilityLabel("확대 카드 닫기")
                    .accessibilityAddTraits(.isButton)
            }

            cardInteractiveCore
                .scaleEffect(effectiveScale)
                .zIndex(isFlipped ? 20 : 1)
        }
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                ambientShimmerPhase = 1.35
            }
        }
    }

    // MARK: - Subviews
    private var cardInteractiveCore: some View {
        GeometryReader { proxy in
            let size = proxy.size

            CardFlip3DContainer(
                angle: isFlipped ? 180 : 0,
                reduceMotion: reduceMotion
            ) {
                styledCardFace(isBack: false, size: size) {
                    front()
                }
            } back: {
                styledCardFace(isBack: true, size: size) {
                    back()
                }
            }
            .frame(width: size.width, height: size.height)
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : tiltX),
                axis: (x: 1, y: 0, z: 0),
                perspective: 0.55
            )
            .rotation3DEffect(
                .degrees(reduceMotion ? 0 : tiltY),
                axis: (x: 0, y: 1, z: 0),
                perspective: 0.55
            )
            .shadow(
                color: glowShadowColor,
                radius: isFlipped ? 28 : 14,
                x: CGFloat(-tiltY * 0.5),
                y: isFlipped ? 14 : 9
            )
            .contentShape(RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous))
            .onTapGesture {
                handleCardTap()
            }
            .modifier(
                ConditionalTiltGestureModifier(
                    isEnabled: enablesInteractiveTilt && !reduceMotion,
                    isInsideHorizontalScroll: isInsideHorizontalScroll,
                    cardSize: size,
                    onTiltChanged: { newTiltX, newTiltY, normalizedOffset in
                        if !didFireTouchHaptic {
                            didFireTouchHaptic = true
                            isPressingCard = true
                            haptics.playCardTouchDown()
                        }
                        tiltX = newTiltX
                        tiltY = newTiltY
                        dragProgress = normalizedOffset
                    },
                    onTiltReset: {
                        didFireTouchHaptic = false
                        withAnimation(tiltSettleSpring) {
                            isPressingCard = false
                            tiltX = 0
                            tiltY = 0
                            dragProgress = .zero
                        }
                    }
                )
            )
        }
        .aspectRatio(2.5 / 3.5, contentMode: .fit)
    }

    @ViewBuilder
    private func styledCardFace<Face: View>(
        isBack: Bool,
        size: CGSize,
        @ViewBuilder content: () -> Face
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)

        ZStack {
            content()
                .frame(width: size.width, height: size.height)
                .clipped()

            // 앞면/뒷면 공통 홀로그램 광택 + 터치 틸트 스페큘러 반사
            HolographicFoilOverlay(
                tiltX: tiltX,
                tiltY: tiltY,
                dragProgress: dragProgress,
                ambientPhase: ambientShimmerPhase,
                glowColor: glowColor,
                isBackFace: isBack,
                reduceMotion: reduceMotion
            )
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay {
            // 프리미엄 트레이딩 카드 메탈릭 림 & 뒷면 보상 하이라이트
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: isBack
                            ? [
                                glowColor.opacity(0.95),
                                Color.white.opacity(colorScheme == .dark ? 0.75 : 0.90),
                                glowColor.opacity(0.65),
                                Color.white.opacity(0.40)
                            ]
                            : [
                                Color.white.opacity(colorScheme == .dark ? 0.42 : 0.72),
                                glowColor.opacity(0.55),
                                Color.white.opacity(0.20),
                                glowColor.opacity(0.45)
                            ],
                        startPoint: UnitPoint(
                            x: 0.15 + Double(dragProgress.width) * 0.35,
                            y: 0.05 + Double(dragProgress.height) * 0.35
                        ),
                        endPoint: UnitPoint(
                            x: 0.85 - Double(dragProgress.width) * 0.35,
                            y: 0.95 - Double(dragProgress.height) * 0.35
                        )
                    ),
                    lineWidth: isBack ? 2.4 : 1.6
                )
                .allowsHitTesting(false)
        }
        .overlay {
            if isBack {
                shape
                    .stroke(glowColor.opacity(colorScheme == .dark ? 0.55 : 0.40), lineWidth: 5)
                    .blur(radius: 7)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Derived Visuals
    private var effectiveScale: CGFloat {
        if isFlipped {
            return expandedScale
        }
        return isPressingCard && !reduceMotion ? 0.985 : 1.0
    }

    private var glowShadowColor: Color {
        if isFlipped {
            return glowColor.opacity(colorScheme == .dark ? 0.55 : 0.38)
        }
        return colorScheme == .dark
            ? glowColor.opacity(0.24)
            : Color.black.opacity(0.16)
    }

    // MARK: - Actions
    private func handleCardTap() {
        if let onTapFlipRequest {
            onTapFlipRequest()
            return
        }
        performFlip(to: !isFlipped)
    }

    private func performFlip(to targetFlipped: Bool) {
        if targetFlipped {
            haptics.playCardFlipStart()
        } else {
            haptics.playCardFlipDismiss()
        }

        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.25) : flipSpring
        withAnimation(animation) {
            tiltX = 0
            tiltY = 0
            dragProgress = .zero
            isFlipped = targetFlipped
        } completion: {
            if targetFlipped {
                haptics.playCardFlipRevealComplete()
            }
        }
    }
}

// MARK: - Animatable 90° 면 전환 & 좌우 반전 보정 3D 컨테이너

private struct CardFlip3DContainer<Front: View, Back: View>: View, Animatable {
    var angle: Double
    let reduceMotion: Bool
    @ViewBuilder let front: () -> Front
    @ViewBuilder let back: () -> Back

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    private var isShowingBack: Bool {
        angle >= 90.0
    }

    var body: some View {
        ZStack {
            front()
                .opacity(isShowingBack ? 0 : 1)
                .allowsHitTesting(!isShowingBack)
                .accessibilityHidden(isShowingBack)

            back()
                // 180° 반전 보정으로 뒷면 텍스트·이미지가 거울처럼 뒤집히지 않도록 유지
                .rotation3DEffect(.degrees(reduceMotion ? 0 : 180), axis: (x: 0, y: 1, z: 0))
                .opacity(isShowingBack ? 1 : 0)
                .allowsHitTesting(isShowingBack)
                .accessibilityHidden(!isShowingBack)
        }
        .rotation3DEffect(
            .degrees(reduceMotion ? 0 : angle),
            axis: (x: 0, y: 1, z: 0),
            perspective: 0.5
        )
    }
}

// MARK: - 홀로그램 광택(Shimmer) & 틸트 반응형 스페큘러 레이어

private struct HolographicFoilOverlay: View {
    let tiltX: Double
    let tiltY: Double
    let dragProgress: CGSize
    let ambientPhase: CGFloat
    let glowColor: Color
    let isBackFace: Bool
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let tiltMagnitude = min(1.0, (abs(tiltX) + abs(tiltY)) / 18.0)
        let activeBoost = isBackFace ? 0.14 : 0.22
        let shimmerOpacity = (reduceMotion ? 0.06 : activeBoost) + tiltMagnitude * 0.24

        let shiftX = Double(dragProgress.width) * 0.45
        let shiftY = Double(dragProgress.height) * 0.45
        let sweep = reduceMotion ? 0.5 : Double(ambientPhase)

        ZStack {
            // 1. 무지개 프리즘 홀로그램 밴드 (드래그 틸트 + 은은한 자동 흐름 연동)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: max(0.0, min(0.95, sweep - 0.36 + shiftX))),
                    .init(color: Color(red: 0.45, green: 0.85, blue: 1.0).opacity(shimmerOpacity), location: max(0.02, min(0.96, sweep - 0.18 + shiftX))),
                    .init(color: Color(red: 0.96, green: 0.62, blue: 0.96).opacity(shimmerOpacity * 1.05), location: max(0.04, min(0.97, sweep + shiftX))),
                    .init(color: Color(red: 1.0, green: 0.88, blue: 0.48).opacity(shimmerOpacity * 0.95), location: max(0.06, min(0.98, sweep + 0.16 + shiftX))),
                    .init(color: Color(red: 0.52, green: 0.96, blue: 0.78).opacity(shimmerOpacity * 0.85), location: max(0.08, min(0.99, sweep + 0.30 + shiftX))),
                    .init(color: .clear, location: max(0.10, min(1.0, sweep + 0.46 + shiftX)))
                ],
                startPoint: UnitPoint(x: 0.0 + shiftX * 0.3, y: 0.0 + shiftY * 0.3),
                endPoint: UnitPoint(x: 1.0 + shiftX * 0.3, y: 1.0 + shiftY * 0.3)
            )
            .blendMode(colorScheme == .dark ? .screen : .plusLighter)

            // 2. 손가락 기울기 지점을 따라 이동하는 글래스 스페큘러 하이라이트
            RadialGradient(
                colors: [
                    Color.white.opacity((isBackFace ? 0.16 : 0.28) + tiltMagnitude * 0.22),
                    glowColor.opacity(0.08 + tiltMagnitude * 0.12),
                    .clear
                ],
                center: UnitPoint(
                    x: max(0.08, min(0.92, 0.28 + Double(dragProgress.width) * 0.48)),
                    y: max(0.08, min(0.92, 0.22 + Double(dragProgress.height) * 0.48))
                ),
                startRadius: 6,
                endRadius: 210
            )
            .blendMode(.softLight)

            // 3. 상단 대각선 글로스 엣지 (포켓몬 카드 코팅 질감)
            LinearGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.16 : 0.22),
                    .clear
                ],
                startPoint: .topLeading,
                endPoint: .center
            )
            .blendMode(.softLight)
        }
    }
}

// MARK: - 가로 스크롤 충돌 방지형 터치 드래그 3D 틸트 제스처 모디파이어

private struct ConditionalTiltGestureModifier: ViewModifier {
    let isEnabled: Bool
    let isInsideHorizontalScroll: Bool
    let cardSize: CGSize
    let onTiltChanged: (Double, Double, CGSize) -> Void
    let onTiltReset: () -> Void

    func body(content: Content) -> some View {
        if !isEnabled {
            content
        } else if isInsideHorizontalScroll {
            // 가로 카드 덱 내부에서는 수평 스와이프 페이징을 방해하지 않도록 simultaneousGesture + 방향 임계값 적용
            content.simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .local)
                    .onChanged { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        // 명백한 가로 스크롤 스와이프가 시작되면 틸트를 즉시 풀어 ScrollView 페이징에 양보
                        if abs(dx) > 16 && abs(dx) > abs(dy) * 1.35 {
                            onTiltReset()
                            return
                        }
                        applyTilt(for: value)
                    }
                    .onEnded { _ in
                        onTiltReset()
                    }
            )
        } else {
            // 단독/확대 카드에서는 360° 자유로운 터치 드래그 3D 틸트 + 홀로그램 시뮬레이션
            content.gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .local)
                    .onChanged { value in
                        applyTilt(for: value)
                    }
                    .onEnded { _ in
                        onTiltReset()
                    }
            )
        }
    }

    private func applyTilt(for value: DragGesture.Value) {
        let width = max(cardSize.width, 1)
        let height = max(cardSize.height, 1)

        // 터치 위치와 드래그 변위를 혼합해 시뮬레이터 마우스 드래그에서도 즉각적이고 입체적인 틸트 구현
        let posNormX = ((value.location.x / width) - 0.5) * 2.0
        let posNormY = ((value.location.y / height) - 0.5) * 2.0
        let transNormX = value.translation.width / (width * 0.45)
        let transNormY = value.translation.height / (height * 0.45)

        let normX = max(-1.0, min(1.0, (posNormX * 0.55) + (transNormX * 0.45)))
        let normY = max(-1.0, min(1.0, (posNormY * 0.55) + (transNormY * 0.45)))

        let maxAngle: Double = isInsideHorizontalScroll ? 11.5 : 15.0
        let tiltY = Double(normX) * maxAngle
        let tiltX = Double(-normY) * maxAngle

        onTiltChanged(tiltX, tiltY, CGSize(width: normX, height: normY))
    }
}

// MARK: - Preview (샘플 여행지 카드 데이터로 즉시 테스트)

private struct FlippableCardPreviewHost: View {
    @State private var isFlipped: Bool
    let sampleTitle: String
    let sampleTagline: String
    let accentColor: Color

    init(
        initiallyFlipped: Bool = false,
        sampleTitle: String = "성수·서울숲",
        sampleTagline: String = "감각적인 팝업과 초록빛 서울숲의 하루",
        accentColor: Color = Color(red: 0.14, green: 0.62, blue: 0.48)
    ) {
        _isFlipped = State(initialValue: initiallyFlipped)
        self.sampleTitle = sampleTitle
        self.sampleTagline = sampleTagline
        self.accentColor = accentColor
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()

            FlippableDetailCardView(
                isFlipped: $isFlipped,
                glowColor: accentColor,
                expandedScale: 1.26
            ) {
                ZStack(alignment: .bottomLeading) {
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.25, blue: 0.22),
                            Color(red: 0.15, green: 0.52, blue: 0.42),
                            Color(red: 0.07, green: 0.16, blue: 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("SEOUL · PICK 01")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.monospaced)
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.white.opacity(0.16), in: Capsule())

                            Spacer()

                            Image(systemName: "sparkles")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(Color(red: 1.0, green: 0.88, blue: 0.46))
                        }

                        Spacer()

                        Image(systemName: "tree.fill")
                            .font(.system(size: 52, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 12)

                        Text(sampleTitle)
                            .font(.title2.weight(.bold))
                            .fontDesign(.serif)
                            .foregroundStyle(.white)

                        Text(sampleTagline)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.84))

                        Label("탭해서 3D 뒤집기 · 드래그로 틸트", systemImage: "hand.tap.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.top, 4)
                    }
                    .padding(18)
                }
            } back: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("DESTINATION DETAIL")
                                .font(.caption2.weight(.bold))
                                .fontDesign(.monospaced)
                                .foregroundStyle(accentColor)
                            Text(sampleTitle)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.primary)
                        }
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.6, dampingFraction: 0.75)) {
                                isFlipped = false
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(sampleTagline)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(alignment: .leading, spacing: 6) {
                        Label("서울숲 공원 · 도심 숲 산책", systemImage: "building.columns.fill")
                        Label("대림창고 갤러리 카페 · 베이커리", systemImage: "cup.and.saucer.fill")
                        Label("성수 연무장 로컬 식당 · 브런치", systemImage: "fork.knife")
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)

                    Spacer()

                    Text("이 여행지로 코스 만들기")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
            }
            .frame(width: 248)
        }
    }
}

#Preview("3D 카드 앞면 (라이트)") {
    FlippableCardPreviewHost(initiallyFlipped: false)
}

#Preview("3D 카드 뒷면 확대 (다크)") {
    FlippableCardPreviewHost(initiallyFlipped: true)
        .preferredColorScheme(.dark)
}

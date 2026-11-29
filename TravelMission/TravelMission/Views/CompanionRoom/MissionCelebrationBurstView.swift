import SwiftUI

// MARK: - Deterministic Seeded RNG (Canvas 파티클 프레임 안정성 보장)

private struct SeededRNG {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func nextUInt64() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    mutating func unit() -> CGFloat {
        let value = nextUInt64() & 0x00FF_FFFF
        return CGFloat(value) / CGFloat(0x00FF_FFFF)
    }
}

private struct CelebrationParticle {
    let angle: CGFloat
    let speed: CGFloat
    let size: CGFloat
    let spin: CGFloat
    let colorIndex: Int
    let isCapsule: Bool
}

// MARK: - 스프링 물리 + 결정론적 Canvas 축하 파티클 버스트

/// 미션 인증 통과 시 스프링 물리 감속과 결정론적 파티클 버스트로 축하 피드백을 렌더링합니다.
/// `accessibilityReduceMotion`이 켜진 경우 파티클 모션을 생략합니다.
struct MissionCelebrationBurstView: View {
    let trigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burstStartDate: Date?
    @State private var particles: [CelebrationParticle] = []

    private let burstDuration: TimeInterval = 1.65
    private let palette: [Color] = [
        Color.green,
        Color.mint,
        Color.accentColor,
        Color.orange,
        Color.yellow
    ]

    var body: some View {
        Group {
            if !reduceMotion, let startDate = burstStartDate, !particles.isEmpty {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                    let elapsed = context.date.timeIntervalSince(startDate)
                    if elapsed < burstDuration {
                        Canvas { canvasContext, size in
                            drawParticles(
                                in: &canvasContext,
                                size: size,
                                elapsed: elapsed
                            )
                        }
                        .allowsHitTesting(false)
                    }
                }
            }
        }
        .onChange(of: trigger) { _, newValue in
            guard newValue > 0, !reduceMotion else { return }
            particles = Self.generateParticles(seed: UInt64(newValue) &* 2_654_435_761)
            burstStartDate = Date()
        }
        .accessibilityHidden(true)
    }

    private func drawParticles(
        in context: inout GraphicsContext,
        size: CGSize,
        elapsed: TimeInterval
    ) {
        let progress = CGFloat(min(max(elapsed / burstDuration, 0), 1))
        let origin = CGPoint(x: size.width * 0.5, y: size.height * 0.36)
        // 초반 폭발 후 부드럽게 감속하는 탄성 곡선 + 중력 낙하
        let radialEase = 1 - pow(1 - progress, 3)
        let gravityDrop = 95 * progress * progress
        let fadeOut = progress < 0.65 ? 1.0 : max(0, 1 - (progress - 0.65) / 0.35)

        for particle in particles {
            let distance = particle.speed * radialEase
            let x = origin.x + cos(particle.angle) * distance
            let y = origin.y + sin(particle.angle) * distance + gravityDrop
            let rotation = Angle.radians(Double(particle.spin * progress * 6.0))
            let color = palette[particle.colorIndex % palette.count].opacity(Double(fadeOut))

            var particleContext = context
            particleContext.translateBy(x: x, y: y)
            particleContext.rotate(by: rotation)

            if particle.isCapsule {
                let rect = CGRect(
                    x: -particle.size * 0.7,
                    y: -particle.size * 0.3,
                    width: particle.size * 1.4,
                    height: particle.size * 0.6
                )
                particleContext.fill(
                    Path(roundedRect: rect, cornerRadius: particle.size * 0.3),
                    with: .color(color)
                )
            } else {
                let rect = CGRect(
                    x: -particle.size * 0.5,
                    y: -particle.size * 0.5,
                    width: particle.size,
                    height: particle.size
                )
                particleContext.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
    }

    private static func generateParticles(seed: UInt64) -> [CelebrationParticle] {
        var rng = SeededRNG(seed: seed)
        return (0..<26).map { index in
            let baseAngle = (CGFloat(index) / 26.0) * (.pi * 2)
            let jitter = (rng.unit() - 0.5) * 0.28
            return CelebrationParticle(
                angle: baseAngle + jitter,
                speed: 75 + rng.unit() * 110,
                size: 5 + rng.unit() * 5.5,
                spin: (rng.unit() - 0.5) * 3.0,
                colorIndex: index,
                isCapsule: index % 2 == 0
            )
        }
    }
}

#Preview("축하 파티클 버스트") {
    struct Demo: View {
        @State private var trigger = 0
        var body: some View {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                MissionCelebrationBurstView(trigger: trigger)
                Button("축하 터뜨리기") {
                    trigger += 1
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
    return Demo()
}

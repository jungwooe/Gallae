import CoreHaptics
import Foundation

/// CoreHaptics 기반 마이크로인터랙션 진동 피드백 매니저.
/// 하드웨어 미지원 기기(시뮬레이터·Preview 포함)에서는 조용히 무시됩니다.
final class HapticsManager {
    static let shared = HapticsManager()

    private var engine: CHHapticEngine?
    private let supportsHaptics: Bool

    private init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        prepareEngineIfNeeded()
    }

    /// 옵션 선택 시 가볍고 또렷한 틱
    func playSelectionTick() {
        playTransientPattern([
            (time: 0.0, intensity: 0.42, sharpness: 0.72)
        ])
    }

    /// 인원 선택 후 동행 관계 영역이 스프링으로 펼쳐질 때의 2단 촉감
    func playDrawerExpand() {
        playTransientPattern([
            (time: 0.0, intensity: 0.38, sharpness: 0.60),
            (time: 0.065, intensity: 0.58, sharpness: 0.78)
        ])
    }

    /// '서울 5개 권역 랜덤 추천받기' 탭 시 경쾌한 3박자 롤 패턴
    func playRandomRoll() {
        playTransientPattern([
            (time: 0.0, intensity: 0.35, sharpness: 0.55),
            (time: 0.055, intensity: 0.55, sharpness: 0.70),
            (time: 0.12, intensity: 0.85, sharpness: 0.85)
        ])
    }

    /// 모든 조건 선택 후 완료 CTA 탭 시 안정적인 완료 패턴
    func playSuccessConfirm() {
        playTransientPattern([
            (time: 0.0, intensity: 0.50, sharpness: 0.50),
            (time: 0.09, intensity: 0.90, sharpness: 0.80)
        ])
    }

    // MARK: - Private

    private func prepareEngineIfNeeded() {
        guard supportsHaptics else { return }
        if engine != nil { return }

        do {
            let newEngine = try CHHapticEngine()
            newEngine.playsHapticsOnly = true
            newEngine.stoppedHandler = { [weak self] _ in
                Task { @MainActor in
                    self?.engine = nil
                }
            }
            newEngine.resetHandler = { [weak self] in
                Task { @MainActor in
                    try? self?.engine?.start()
                }
            }
            try newEngine.start()
            engine = newEngine
        } catch {
            engine = nil
        }
    }

    private func playTransientPattern(_ beats: [(time: TimeInterval, intensity: Float, sharpness: Float)]) {
        guard supportsHaptics else { return }
        prepareEngineIfNeeded()
        guard let engine else { return }

        let events = beats.map { beat in
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: beat.intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: beat.sharpness)
                ],
                relativeTime: beat.time
            )
        }

        do {
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // 백그라운드 복귀 직후 엔진 정지 상태일 수 있으므로 다음 입력에 재초기화되도록 정리
            self.engine = nil
        }
    }
}

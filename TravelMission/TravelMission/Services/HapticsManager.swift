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

    /// 미션 완료 버튼 탭 시 경쾌하게 상승하는 3박자 축하 햅틱
    func playMissionComplete() {
        playTransientPattern([
            (time: 0.0, intensity: 0.55, sharpness: 0.65),
            (time: 0.075, intensity: 0.78, sharpness: 0.78),
            (time: 0.16, intensity: 1.0, sharpness: 0.92)
        ])
    }

    /// 현장 GPS 반경 확인 통과 시 또렷한 잠금 2박자 햅틱
    func playGPSLocked() {
        playTransientPattern([
            (time: 0.0, intensity: 0.48, sharpness: 0.80),
            (time: 0.065, intensity: 0.72, sharpness: 0.90)
        ])
    }

    /// AI 사진 미션 인증 통과 시 폭죽처럼 터지는 4박자 축하 피드백
    func playMissionCelebration() {
        playTransientPattern([
            (time: 0.0, intensity: 0.52, sharpness: 0.62),
            (time: 0.07, intensity: 0.76, sharpness: 0.75),
            (time: 0.145, intensity: 0.95, sharpness: 0.88),
            (time: 0.24, intensity: 1.0, sharpness: 0.96)
        ])
    }

    /// 3회차 소프트 락(신뢰 통과) 시 따뜻하고 경쾌한 안도 패턴
    func playSoftLockPass() {
        playTransientPattern([
            (time: 0.0, intensity: 0.45, sharpness: 0.45),
            (time: 0.09, intensity: 0.70, sharpness: 0.65),
            (time: 0.19, intensity: 0.88, sharpness: 0.82)
        ])
    }

    /// 다른 동행자가 실시간으로 미션을 완료했을 때의 부드러운 더블 펄스 알림
    func playCompanionSyncPulse() {
        playTransientPattern([
            (time: 0.0, intensity: 0.45, sharpness: 0.52),
            (time: 0.11, intensity: 0.72, sharpness: 0.74)
        ])
    }

    /// 초대 코드/링크 복사 시 깔끔한 단발 확인 틱
    func playCopyConfirm() {
        playTransientPattern([
            (time: 0.0, intensity: 0.62, sharpness: 0.88)
        ])
    }

    /// 잘못된 6자리 방 코드 입력 등 오류 피드백 햅틱
    func playErrorShake() {
        playTransientPattern([
            (time: 0.0, intensity: 0.75, sharpness: 0.90),
            (time: 0.08, intensity: 0.65, sharpness: 0.85),
            (time: 0.16, intensity: 0.50, sharpness: 0.80)
        ])
    }

    /// 3D 랜덤 카드 터치·틸트 시작 시 가벼운 촉감
    func playCardTouchDown() {
        playTransientPattern([
            (time: 0.0, intensity: 0.34, sharpness: 0.68)
        ])
    }

    /// 3D 랜덤 카드 탭 → 회전 시작 시 가벼운 임팩트
    func playCardFlipStart() {
        playTransientPattern([
            (time: 0.0, intensity: 0.48, sharpness: 0.78)
        ])
    }

    /// 3D 랜덤 카드 180도 회전·확대 완료 시 묵직하고 쫀득한 보상 임팩트
    func playCardFlipRevealComplete() {
        playTransientPattern([
            (time: 0.0, intensity: 0.90, sharpness: 0.48),
            (time: 0.075, intensity: 0.58, sharpness: 0.84)
        ])
    }

    /// 확대된 3D 카드 닫기(원위치 복귀) 시 부드러운 정착 햅틱
    func playCardFlipDismiss() {
        playTransientPattern([
            (time: 0.0, intensity: 0.42, sharpness: 0.56)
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

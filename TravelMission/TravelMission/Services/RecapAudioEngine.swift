import AVFoundation
import Foundation
import Observation

// MARK: - AVFoundation 기반 로컬 리캡 BGM 신디사이저

/// 외부 MP3 에셋 없이도 부드러운 로파이·어쿠스틱 코드 진행 배경음악을
/// AVAudioFile(WAV)로 합성해 실시간 슬라이드쇼 재생 및 MP4 영상 합성에 제공합니다.
nonisolated enum RecapAudioSynthesizer {
    private static let sampleRate: Double = 44_100

    /// 지정된 트랙과 재생 길이(초)에 맞는 스테레오 오디오 파일을 임시 디렉터리에 생성합니다.
    static func synthesizeTrack(_ track: RecapMusicTrack, durationSeconds: Double) throws -> URL? {
        guard track.hasAudio, durationSeconds > 0.2 else { return nil }

        let totalFrames = AVAudioFrameCount(max(1, Int((durationSeconds * sampleRate).rounded())))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames) else {
            return nil
        }
        buffer.frameLength = totalFrames

        let chords = chordProgression(for: track)
        let beatDuration = beatLengthSeconds(for: track)
        let chordDuration = beatDuration * 4.0

        guard let leftChannel = buffer.floatChannelData?[0],
              let rightChannel = buffer.floatChannelData?[1] else {
            return nil
        }

        let fadeInSec = min(0.8, durationSeconds * 0.15)
        let fadeOutSec = min(1.4, durationSeconds * 0.25)

        for frame in 0..<Int(totalFrames) {
            let t = Double(frame) / sampleRate
            let chordIndex = Int(t / chordDuration) % chords.count
            let localChordTime = t.truncatingRemainder(dividingBy: chordDuration)
            let beatIndex = Int(localChordTime / beatDuration)
            let localBeatTime = localChordTime.truncatingRemainder(dividingBy: beatDuration)

            let chord = chords[chordIndex]

            // 부드러운 패드 엔벨로프 (코드 전환 시 어택/릴리즈)
            let padAttack = min(1.0, localChordTime / 0.14)
            let padDecay = exp(-localChordTime * 0.55)
            let padEnv = padAttack * padDecay

            // 따뜻한 하모닉 코드 레이어
            var sampleL: Double = 0.0
            var sampleR: Double = 0.0
            for (idx, freq) in chord.enumerated() {
                let phase = 2.0 * Double.pi * freq * t
                let fundamental = sin(phase)
                let overtone = 0.22 * sin(phase * 2.0) + 0.06 * sin(phase * 3.0)
                let voice = (fundamental + overtone) * padEnv * 0.14
                // 미세한 스테레오 패닝
                let pan = Double(idx % 2 == 0 ? 0.42 : 0.58)
                sampleL += voice * (1.0 - pan * 0.35)
                sampleR += voice * (0.65 + pan * 0.35)
            }

            // 아르페지오 멜로디 플럭 (박자마다 산뜻한 톤)
            let arpFreq = chord[beatIndex % chord.count] * 2.0
            let arpEnv = min(1.0, localBeatTime / 0.015) * exp(-localBeatTime * 4.2)
            let arpTone = (sin(2.0 * Double.pi * arpFreq * t) + 0.18 * sin(4.0 * Double.pi * arpFreq * t))
                * arpEnv * 0.11

            sampleL += arpTone * 0.92
            sampleR += arpTone * 1.08

            // 마스터 페이드 인 / 아웃
            var masterGain = 1.0
            if t < fadeInSec {
                masterGain *= max(0.0, t / fadeInSec)
            }
            if t > durationSeconds - fadeOutSec {
                masterGain *= max(0.0, (durationSeconds - t) / fadeOutSec)
            }

            leftChannel[frame] = Float(max(-0.92, min(0.92, sampleL * masterGain)))
            rightChannel[frame] = Float(max(-0.92, min(0.92, sampleR * masterGain)))
        }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("recap_bgm_\(track.rawValue)_\(Int(durationSeconds.rounded())).wav")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try? FileManager.default.removeItem(at: fileURL)
        }

        let audioFile = try AVAudioFile(
            forWriting: fileURL,
            settings: format.settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try audioFile.write(from: buffer)
        return fileURL
    }

    private static func beatLengthSeconds(for track: RecapMusicTrack) -> Double {
        switch track {
        case .seochonAcoustic: 60.0 / 88.0
        case .seongsuCityPop: 60.0 / 106.0
        case .hangangSunsetPiano: 60.0 / 74.0
        case .silent: 1.0
        }
    }

    private static func chordProgression(for track: RecapMusicTrack) -> [[Double]] {
        switch track {
        case .seochonAcoustic:
            // Cmaj7 -> Am7 -> Fmaj7 -> G6
            return [
                [261.63, 329.63, 392.00, 493.88],
                [220.00, 261.63, 329.63, 392.00],
                [174.61, 220.00, 261.63, 329.63],
                [196.00, 246.94, 293.66, 329.63]
            ]
        case .seongsuCityPop:
            // Dmaj7 -> Bm7 -> Gmaj7 -> A7
            return [
                [293.66, 369.99, 440.00, 554.37],
                [246.94, 293.66, 369.99, 440.00],
                [196.00, 246.94, 293.66, 369.99],
                [220.00, 277.18, 329.63, 392.00]
            ]
        case .hangangSunsetPiano:
            // Fmaj7 -> Em7 -> Dm7 -> Cmaj7
            return [
                [174.61, 220.00, 261.63, 329.63],
                [164.81, 196.00, 246.94, 293.66],
                [146.83, 174.61, 220.00, 261.63],
                [130.81, 196.00, 246.94, 329.63]
            ]
        case .silent:
            return []
        }
    }
}

// MARK: - 슬라이드쇼 실시간 배경음악 플레이어

private nonisolated final class AudioPlayerBox: @unchecked Sendable {
    let player: AVAudioPlayer

    init(_ player: AVAudioPlayer) {
        self.player = player
    }
}

@Observable
final class RecapAudioPlayer {
    private(set) var isPlayingAudio = false
    var isMuted = false {
        didSet {
            let targetVolume = currentTargetVolume
            guard let player = audioPlayer else { return }
            let box = AudioPlayerBox(player)
            audioQueue.async {
                box.player.volume = targetVolume
            }
        }
    }

    private static let defaultVolume: Float = 0.72

    /// 모든 AVAudioSession · AVAudioPlayer 호출을 메인 스레드 밖에서 직렬 실행하는 전용 백그라운드 큐
    private let audioQueue = DispatchQueue(
        label: "com.jungwoolee.TravelMission.recapAudio",
        qos: .userInitiated
    )

    private var audioPlayer: AVAudioPlayer?
    private var loadedTrack: RecapMusicTrack?
    private var playbackGeneration: UInt64 = 0

    private var currentTargetVolume: Float {
        isMuted ? 0 : Self.defaultVolume
    }

    func play(track: RecapMusicTrack) {
        guard track.hasAudio else {
            stop()
            return
        }

        if loadedTrack == track, let player = audioPlayer {
            startExistingPlayer(player)
            return
        }

        stop()
        playbackGeneration &+= 1
        let expectedGeneration = playbackGeneration
        let initialVolume = currentTargetVolume
        let queue = audioQueue

        queue.async { [weak self] in
            guard let fileURL = try? RecapAudioSynthesizer.synthesizeTrack(track, durationSeconds: 24.0) else {
                Task { @MainActor [weak self] in
                    guard let self, self.playbackGeneration == expectedGeneration else { return }
                    self.isPlayingAudio = false
                }
                return
            }

            do {
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try? session.setActive(true)

                let player = try AVAudioPlayer(contentsOf: fileURL)
                player.numberOfLoops = -1
                player.volume = initialVolume
                player.prepareToPlay()
                let started = player.play()
                let box = AudioPlayerBox(player)

                Task { @MainActor [weak self] in
                    guard let self, self.playbackGeneration == expectedGeneration else {
                        queue.async {
                            box.player.stop()
                        }
                        return
                    }

                    let latestVolume = self.currentTargetVolume
                    if latestVolume != initialVolume {
                        queue.async {
                            box.player.volume = latestVolume
                        }
                    }

                    self.audioPlayer = box.player
                    self.loadedTrack = track
                    self.isPlayingAudio = started
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.playbackGeneration == expectedGeneration else { return }
                    self.isPlayingAudio = false
                }
            }
        }
    }

    func pause() {
        playbackGeneration &+= 1
        isPlayingAudio = false
        guard let player = audioPlayer else { return }
        let box = AudioPlayerBox(player)
        audioQueue.async {
            box.player.pause()
        }
    }

    func resume(track: RecapMusicTrack) {
        guard track.hasAudio else {
            stop()
            return
        }
        if loadedTrack == track, let player = audioPlayer {
            startExistingPlayer(player)
        } else {
            play(track: track)
        }
    }

    func stop() {
        playbackGeneration &+= 1
        let previousPlayer = audioPlayer
        audioPlayer = nil
        loadedTrack = nil
        isPlayingAudio = false

        guard let previousPlayer else { return }
        let box = AudioPlayerBox(previousPlayer)
        audioQueue.async {
            box.player.stop()
        }
    }

    private func startExistingPlayer(_ player: AVAudioPlayer) {
        playbackGeneration &+= 1
        let expectedGeneration = playbackGeneration
        let targetVolume = currentTargetVolume
        let box = AudioPlayerBox(player)
        let queue = audioQueue

        queue.async { [weak self] in
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setActive(true)

            box.player.volume = targetVolume
            let started = box.player.isPlaying || box.player.play()

            Task { @MainActor [weak self] in
                guard let self, self.playbackGeneration == expectedGeneration else {
                    queue.async {
                        box.player.pause()
                    }
                    return
                }
                self.isPlayingAudio = started
            }
        }
    }
}

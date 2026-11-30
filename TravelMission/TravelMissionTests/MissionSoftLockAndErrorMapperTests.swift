import Foundation
import Testing
@testable import TravelMission

@Suite("3회차 사진 미션 소프트 락 & 오류 매퍼 (AppErrorMapper)")
struct MissionSoftLockAndErrorMapperTests {

    private func makeFailedVerifyResponse(
        gpsVerified: Bool = true,
        failureCount: Int = 1
    ) -> MissionVerifyResponse {
        MissionVerifyResponse(
            passed: false,
            comment: "조금만 더 장소나 음식 포인트가 잘 보이게 한 번 더 찍어볼까요?",
            gpsVerified: gpsVerified,
            distanceMeters: gpsVerified ? 32.0 : 420.0,
            allowedRadiusMeters: 150,
            verificationStage: gpsVerified ? .aiFailed : .gpsFailed,
            softLockApplied: false,
            failureCount: failureCount,
            remainingAttemptsUntilSoftLock: max(0, 2 - failureCount),
            aiProvider: "gemini-2.5-flash-lite"
        )
    }

    @Test("1·2회차 AI 판별 실패에서는 소프트 락이 발동하지 않고 3회차 예고 상태로 전환된다")
    func softLockRemainsInactiveOnFirstTwoAIFailures() {
        let first = MissionSoftLockPolicy.evaluate(
            response: makeFailedVerifyResponse(gpsVerified: true, failureCount: 1),
            previousFailureCount: 0
        )
        #expect(first.resolvedResponse.passed == false)
        #expect(first.resolvedResponse.softLockApplied == false)
        #expect(first.updatedFailureCount == 1)
        #expect(first.resolvedResponse.remainingAttemptsUntilSoftLock == 1)
        #expect(MissionSoftLockPolicy.willTriggerSoftLockOnNextSubmit(gpsVerified: true, consecutiveFailureCount: first.updatedFailureCount) == false)

        let second = MissionSoftLockPolicy.evaluate(
            response: makeFailedVerifyResponse(gpsVerified: true, failureCount: 2),
            previousFailureCount: first.updatedFailureCount
        )
        #expect(second.resolvedResponse.passed == false)
        #expect(second.resolvedResponse.softLockApplied == false)
        #expect(second.updatedFailureCount == 2)
        #expect(second.resolvedResponse.remainingAttemptsUntilSoftLock == 0)
        #expect(MissionSoftLockPolicy.willTriggerSoftLockOnNextSubmit(gpsVerified: true, consecutiveFailureCount: second.updatedFailureCount) == true)
    }

    @Test("2회 연속 실패 후 3회차 GPS 인증 제출 시 자동 신뢰 통과(소프트 락)가 적용된다")
    func softLockAutoPassesOnThirdGPSVerifiedAttempt() {
        let third = MissionSoftLockPolicy.evaluate(
            response: makeFailedVerifyResponse(gpsVerified: true, failureCount: 3),
            previousFailureCount: 2
        )

        #expect(third.resolvedResponse.passed == true)
        #expect(third.resolvedResponse.softLockApplied == true)
        #expect(third.resolvedResponse.verificationStage == .softLockPassed)
        #expect(third.resolvedResponse.aiProvider == "soft-lock")
        #expect(third.resolvedResponse.remainingAttemptsUntilSoftLock == 0)
        #expect(third.updatedFailureCount == 0)
    }

    @Test("GPS 반경 미통과 상태에서는 3회차라도 소프트 락이 적용되지 않는다")
    func softLockDoesNotApplyWhenGPSFailed() {
        let result = MissionSoftLockPolicy.evaluate(
            response: makeFailedVerifyResponse(gpsVerified: false, failureCount: 3),
            previousFailureCount: 2
        )

        #expect(result.resolvedResponse.passed == false)
        #expect(result.resolvedResponse.softLockApplied == false)
        #expect(result.resolvedResponse.verificationStage == .gpsFailed)
        #expect(result.updatedFailureCount == 2)
    }

    @Test("소프트 락 통과 응답을 받은 MissionBoardViewModel이 미션을 완료 처리하고 신뢰 통과 배지를 기록한다")
    func missionBoardCompletesMissionOnSoftLockResponse() async {
        let session = PreviewRoomService.sampleSession()
        let store = ActiveRoomStore.preview()
        let viewModel = MissionBoardViewModel(
            session: session,
            roomService: PreviewRoomService(),
            activeRoomStore: store
        )

        guard let targetMission = viewModel.activeMission else {
            Issue.record("미완료 활성 미션이 필요합니다.")
            return
        }

        let softLockResponse = MissionVerifyResponse(
            passed: true,
            comment: "현장 GPS 방문을 신뢰해 3회차에 자동 통과했어요!",
            gpsVerified: true,
            distanceMeters: 21.0,
            allowedRadiusMeters: 150,
            verificationStage: .softLockPassed,
            softLockApplied: true,
            failureCount: 3,
            remainingAttemptsUntilSoftLock: 0,
            aiProvider: "soft-lock"
        )

        await viewModel.completeMissionAfterVerification(
            targetMission,
            response: softLockResponse,
            photo: nil
        )

        let updatedMission = viewModel.missions.first(where: { $0.id == targetMission.id })
        #expect(updatedMission?.isCompleted == true)
        #expect(viewModel.softLockPassedMissionIDs.contains(targetMission.id))
        #expect(viewModel.verificationComments[targetMission.id] == softLockResponse.comment)
        #expect(viewModel.activeMission?.id != targetMission.id)
    }

    @Test("AppErrorMapper가 네트워크·AI 인증·동행자 방·내보내기 오류를 한국어 안내와 재시도 여부로 변환한다")
    func appErrorMapperConvertsErrorsToKorean() {
        let offline = AppErrorMapper.map(URLError(.notConnectedToInternet))
        #expect(offline.title == "인터넷 연결을 확인해 주세요")
        #expect(offline.isRetryable == true)

        let timeout = AppErrorMapper.map(URLError(.timedOut))
        #expect(timeout.title == "네트워크 응답이 지연되고 있어요")
        #expect(timeout.isRetryable == true)

        let rateLimited = AppErrorMapper.map(MissionVerificationAPIError.serverError(statusCode: 429, message: ""))
        #expect(rateLimited.title == "잠시 요청이 몰렸어요")
        #expect(rateLimited.isRetryable == true)

        let badImage = AppErrorMapper.map(MissionVerificationAPIError.invalidImageFormat(""))
        #expect(badImage.title == "이미지 형식을 확인해 주세요")
        #expect(badImage.isRetryable == false)

        let missingRoom = AppErrorMapper.map(CompanionRoomError.roomNotFound(code: "SEOUL1"))
        #expect(missingRoom.title == "방 정보를 확인해 주세요")
        #expect(missingRoom.message.contains("SEOUL1"))
        #expect(missingRoom.isRetryable == false)

        let photoDenied = AppErrorMapper.map(RecapExportError.photoLibraryPermissionDenied)
        #expect(photoDenied.title == "사진 앨범 접근 권한 필요")
        #expect(photoDenied.isRetryable == false)

        let decoding = AppErrorMapper.map(
            DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "corrupted"))
        )
        #expect(decoding.title == "응답 데이터 형식 오류")
        #expect(decoding.isRetryable == true)
    }
}

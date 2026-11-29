import Foundation
import SwiftUI

// MARK: - 사용자 친화적 한국어 오류 메시지 매퍼

nonisolated struct UserFriendlyErrorInfo: Equatable, Sendable {
    let title: String
    let message: String
    let isRetryable: Bool
}

nonisolated enum AppErrorMapper {
    static func map(_ error: Error, context: String = "요청 처리") -> UserFriendlyErrorInfo {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed:
                return UserFriendlyErrorInfo(
                    title: "인터넷 연결을 확인해 주세요",
                    message: "오프라인 상태이거나 모바일 데이터 연결이 끊어졌어요. 연결 후 다시 시도해 주세요.",
                    isRetryable: true
                )
            case .timedOut:
                return UserFriendlyErrorInfo(
                    title: "네트워크 응답이 지연되고 있어요",
                    message: "서버 응답이 평소보다 오래 걸리고 있어요. 잠시 후 다시 시도해 주세요.",
                    isRetryable: true
                )
            case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost:
                return UserFriendlyErrorInfo(
                    title: "서버에 잠시 연결할 수 없어요",
                    message: "네트워크가 불안정하거나 서버가 준비 중이에요. 잠시 뒤 다시 시도해 주세요.",
                    isRetryable: true
                )
            default:
                return UserFriendlyErrorInfo(
                    title: "네트워크 통신 오류",
                    message: "잠시 네트워크 상태가 고르지 않아요. 다시 한 번 시도해 주세요.",
                    isRetryable: true
                )
            }
        }

        if let verifyError = error as? MissionVerificationAPIError {
            switch verifyError {
            case .invalidURL:
                return UserFriendlyErrorInfo(
                    title: "인증 서버 주소 오류",
                    message: "미션 인증 서버 주소를 확인하지 못했어요. 앱 설정을 확인해 주세요.",
                    isRetryable: false
                )
            case .networkUnavailable:
                return UserFriendlyErrorInfo(
                    title: "인증 서버에 연결하지 못했어요",
                    message: "네트워크 연결이나 백엔드 서버 실행 상태를 확인한 뒤 다시 시도해 주세요.",
                    isRetryable: true
                )
            case .timedOut:
                return UserFriendlyErrorInfo(
                    title: "AI 사진 판별이 지연되고 있어요",
                    message: "네트워크가 느리거나 AI 판별 요청이 잠시 밀려 있어요. 다시 시도해 주세요.",
                    isRetryable: true
                )
            case .invalidImageFormat(let detail):
                return UserFriendlyErrorInfo(
                    title: "이미지 형식을 확인해 주세요",
                    message: detail.isEmpty
                        ? "지원하지 않거나 손상된 사진 파일이에요. JPEG·PNG·HEIC 사진으로 다시 선택해 주세요."
                        : detail,
                    isRetryable: false
                )
            case .serverError(let statusCode, let message):
                let retryable = statusCode >= 500 || statusCode == 429 || statusCode == 408
                let fallbackMsg = statusCode >= 500
                    ? "인증 서버에 일시적인 오류가 발생했어요. 잠시 후 다시 시도해 주세요."
                    : "미션 인증 요청을 처리하지 못했어요. (HTTP \(statusCode))"
                return UserFriendlyErrorInfo(
                    title: statusCode == 429 ? "잠시 요청이 몰렸어요" : "미션 인증 오류",
                    message: message.isEmpty ? fallbackMsg : message,
                    isRetryable: retryable
                )
            }
        }

        if let imageError = error as? MissionImageProcessingError {
            return UserFriendlyErrorInfo(
                title: "사진을 처리할 수 없어요",
                message: imageError.localizedDescription,
                isRetryable: false
            )
        }

        if let roomError = error as? CompanionRoomError {
            switch roomError {
            case .invalidInviteCode, .emptyNickname, .roomNotFound:
                return UserFriendlyErrorInfo(
                    title: "방 정보를 확인해 주세요",
                    message: roomError.localizedDescription,
                    isRetryable: false
                )
            case .invalidRequest:
                return UserFriendlyErrorInfo(
                    title: "방 연동 설정 오류",
                    message: roomError.localizedDescription,
                    isRetryable: false
                )
            case .networkUnavailable, .timedOut, .temporarySupabaseOutage:
                return UserFriendlyErrorInfo(
                    title: "실시간 동기화 서버가 일시적으로 불안정해요",
                    message: roomError.localizedDescription,
                    isRetryable: true
                )
            case .serverError(let statusCode, _):
                return UserFriendlyErrorInfo(
                    title: "동행자 방 동기화 오류",
                    message: statusCode >= 500
                        ? "Supabase 서버에 일시적인 지연이 발생했어요. 잠시 후 다시 시도해 주세요."
                        : roomError.localizedDescription,
                    isRetryable: true
                )
            }
        }

        if let exportError = error as? RecapExportError {
            let isPermissionError: Bool
            if case .photoLibraryPermissionDenied = exportError {
                isPermissionError = true
            } else {
                isPermissionError = false
            }
            return UserFriendlyErrorInfo(
                title: isPermissionError ? "사진 앨범 접근 권한 필요" : "영상 내보내기 오류",
                message: exportError.localizedDescription,
                isRetryable: !isPermissionError
            )
        }

        if let mediaError = error as? MissionMediaStorageError {
            return UserFriendlyErrorInfo(
                title: "추억 사진 저장 오류",
                message: mediaError.localizedDescription,
                isRetryable: true
            )
        }

        if error is DecodingError {
            return UserFriendlyErrorInfo(
                title: "응답 데이터 형식 오류",
                message: "서버 응답을 읽는 중 일시적인 문제가 발생했어요. 다시 시도해 주세요.",
                isRetryable: true
            )
        }

        return UserFriendlyErrorInfo(
            title: "\(context) 중 문제가 발생했어요",
            message: error.localizedDescription.isEmpty
                ? "일시적인 오류가 발생했어요. 잠시 후 다시 시도해 주세요."
                : error.localizedDescription,
            isRetryable: true
        )
    }
}

// MARK: - 앱 전역 재사용 친화적 오류 + 재시도 배너 컴포넌트

struct FriendlyErrorBannerView: View {
    let errorInfo: UserFriendlyErrorInfo
    let onRetry: (() -> Void)?
    let onDismiss: (() -> Void)?

    init(
        errorInfo: UserFriendlyErrorInfo,
        onRetry: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.errorInfo = errorInfo
        self.onRetry = onRetry
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.top, 1)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(errorInfo.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)

                    Text(errorInfo.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("오류 안내 닫기")
                }
            }

            if errorInfo.isRetryable, let onRetry {
                Button(action: onRetry) {
                    Label("다시 시도", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.tactileSelection)
                .accessibilityLabel("오류가 발생한 작업 다시 시도하기")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.red.opacity(0.09),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.red.opacity(0.24), lineWidth: 1)
        }
    }
}

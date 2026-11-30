import PhotosUI
import SwiftUI
import UIKit

// MARK: - Main View: 현장 GPS 확인 & AI 사진 미션 인증 시트

struct MissionVerificationSheet: View {
    let target: MissionVerificationTarget
    let verificationService: any MissionVerifying
    let onVerified: (MissionVerifyResponse, PreparedMissionPhoto?) async -> Void

    @State private var locationManager = LocationVerificationManager()
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var preparedPhoto: PreparedMissionPhoto?
    @State private var isProcessingPhoto = false
    @State private var isVerifying = false
    @State private var verificationResult: MissionVerifyResponse?
    @State private var consecutiveAIFailureCount = 0
    @State private var errorInfo: UserFriendlyErrorInfo?
    @State private var showCameraPicker = false
    @State private var showCameraUnavailableAlert = false
    @State private var mapDestination: MapNavigationDestination?
    @State private var failureShakeOffset: CGFloat = 0
    @State private var celebrationTrigger = 0
    @State private var gpsLockBounceTrigger = 0
    @State private var appeared = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let haptics = HapticsManager.shared

    init(
        target: MissionVerificationTarget,
        verificationService: any MissionVerifying = MissionVerificationAPIService.shared,
        onVerified: @escaping (MissionVerifyResponse, PreparedMissionPhoto?) async -> Void
    ) {
        self.target = target
        self.verificationService = verificationService
        self.onVerified = onVerified
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView {
                    VStack(spacing: 16) {
                        // 1. 대상 미션 요약 카드
                        MissionTargetSummaryCard(
                            target: target,
                            onNavigate: {
                                haptics.playSelectionTick()
                                mapDestination = MapNavigationDestination(
                                    id: target.mission.placeId,
                                    name: target.mission.placeName,
                                    latitude: target.targetCoordinate.lat,
                                    longitude: target.targetCoordinate.lng
                                )
                            }
                        )
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 12)
                            .animation(staggerAnimation(index: 0), value: appeared)

                        // 2. 1차 현장 GPS 반경 확인 카드 (+ 위치 시뮬레이션 디버그 토글)
                        GPSProximityCheckCard(
                            target: target,
                            gpsState: locationManager.gpsState,
                            isSimulationEnabled: Binding(
                                get: { locationManager.isLocationSimulationEnabled },
                                set: { newValue in
                                    haptics.playSelectionTick()
                                    Task {
                                        await locationManager.setLocationSimulationEnabled(newValue, target: target)
                                        if locationManager.gpsState.isVerified {
                                            gpsLockBounceTrigger += 1
                                            haptics.playGPSLocked()
                                        }
                                    }
                                }
                            ),
                            gpsLockBounceTrigger: gpsLockBounceTrigger,
                            onRefreshGPS: {
                                haptics.playSelectionTick()
                                Task {
                                    await runGPSCheck()
                                }
                            }
                        )
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 12)
                        .animation(staggerAnimation(index: 1), value: appeared)

                        // 3. 인증 통과 결과 카드 OR 사진 선택 & AI 판별 섹션
                        if let result = verificationResult, result.passed {
                            VerificationPassedCard(
                                result: result,
                                photo: preparedPhoto,
                                celebrationTrigger: celebrationTrigger,
                                onDone: {
                                    dismiss()
                                }
                            )
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .scale(scale: 0.90).combined(with: .opacity)
                            )
                        } else {
                            // 2차 사진 선택 & 768x768 리사이징 프리뷰 카드
                            PhotoSelectionCard(
                                isGPSVerified: locationManager.gpsState.isVerified,
                                preparedPhoto: preparedPhoto,
                                isProcessingPhoto: isProcessingPhoto,
                                selectedPhotoItem: $selectedPhotoItem,
                                onTapCamera: handleCameraButtonTap,
                                onClearPhoto: {
                                    withAnimation(uiPopSpring) {
                                        preparedPhoto = nil
                                        selectedPhotoItem = nil
                                        errorInfo = nil
                                    }
                                }
                            )
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 12)
                            .animation(staggerAnimation(index: 2), value: appeared)

                            // AI 실패 / 오류 피드백 카드 (스프링 좌우 쉐이크 + 소프트 락 안내 + 재시도)
                            if let result = verificationResult, !result.passed {
                                VerificationFeedbackCard(result: result)
                                    .offset(x: failureShakeOffset)
                                    .transition(
                                        reduceMotion
                                            ? .opacity
                                            : .move(edge: .top).combined(with: .opacity)
                                    )
                            } else if let errorInfo {
                                FriendlyErrorBannerView(
                                    errorInfo: errorInfo,
                                    onRetry: preparedPhoto != nil && locationManager.gpsState.isVerified ? {
                                        Task { await submitVerification() }
                                    } : nil,
                                    onDismiss: {
                                        withAnimation(uiPopSpring) {
                                            self.errorInfo = nil
                                        }
                                    }
                                )
                                .offset(x: failureShakeOffset)
                                .transition(.opacity)
                            }

                            // AI 미션 인증 제출 CTA 버튼
                            verifySubmitButton
                                .opacity(appeared ? 1 : 0)
                                .offset(y: appeared ? 0 : 12)
                                .animation(staggerAnimation(index: 3), value: appeared)
                        }
                    }
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .background(Color(.systemGroupedBackground))

                // 인증 통과 시 스프링 파티클 버스트 오버레이
                MissionCelebrationBurstView(trigger: celebrationTrigger)
            }
            .animation(settleSpring, value: verificationResult)
            .animation(uiPopSpring, value: preparedPhoto != nil)
            .navigationTitle("현장 미션 인증")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") {
                        dismiss()
                    }
                }
            }
            .fullScreenCover(isPresented: $showCameraPicker) {
                CameraImagePicker { capturedImage in
                    Task {
                        await processCapturedImage(capturedImage)
                    }
                }
                .ignoresSafeArea()
            }
            .alert("카메라를 사용할 수 없어요", isPresented: $showCameraUnavailableAlert) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("iOS 시뮬레이터나 카메라가 없는 기기에서는 '사진 보관함'에서 인증 사진을 선택해 주세요.")
            }
            .mapNavigationDialog(destination: $mapDestination)
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    await processPickedPhotoItem(newItem)
                }
            }
            .task {
                appeared = true
                await runGPSCheck()
            }
        }
    }

    // MARK: - Subviews

    private var verifySubmitButton: some View {
        let canSubmit = locationManager.gpsState.isVerified && preparedPhoto != nil && !isVerifying && !isProcessingPhoto

        return Button {
            Task {
                await submitVerification()
            }
        } label: {
            HStack(spacing: 9) {
                if isVerifying {
                    Image(systemName: "sparkles")
                        .font(.body.weight(.semibold))
                        .symbolEffect(.variableColor.iterative.reversing, isActive: isVerifying)
                        .accessibilityHidden(true)

                    Text("Gemini AI가 사진을 확인하고 있어요...")
                        .font(.headline)
                } else {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.body.weight(.semibold))
                        .accessibilityHidden(true)

                    Text(submitButtonTitle)
                        .font(.headline)
                }
            }
            .foregroundStyle(canSubmit ? .white : Color(.secondaryLabel))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(
                canSubmit ? Color.accentColor : Color(.tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .buttonStyle(.tactileSelection)
        .disabled(!canSubmit)
        .accessibilityLabel(submitButtonTitle)
    }

    private var submitButtonTitle: String {
        if !locationManager.gpsState.isVerified {
            return "먼저 현장 GPS 반경을 확인해 주세요"
        }
        if preparedPhoto == nil {
            return "인증 사진을 선택해 주세요"
        }
        if MissionSoftLockPolicy.willTriggerSoftLockOnNextSubmit(
            gpsVerified: locationManager.gpsState.isVerified,
            consecutiveFailureCount: max(consecutiveAIFailureCount, verificationResult?.failureCount ?? 0)
        ) {
            return "3회차 신뢰 통과로 인증하기"
        }
        return "AI 사진 미션 인증하기"
    }

    // MARK: - Actions

    private func runGPSCheck() async {
        await locationManager.checkProximity(to: target)
        if locationManager.gpsState.isVerified {
            gpsLockBounceTrigger += 1
            haptics.playGPSLocked()
        }
    }

    private func handleCameraButtonTap() {
        haptics.playSelectionTick()
        if CameraImagePicker.isCameraAvailable {
            showCameraPicker = true
        } else {
            showCameraUnavailableAlert = true
        }
    }

    private func processPickedPhotoItem(_ item: PhotosPickerItem) async {
        isProcessingPhoto = true
        errorInfo = nil
        defer { isProcessingPhoto = false }

        do {
            guard let rawData = try await item.loadTransferable(type: Data.self) else {
                errorInfo = UserFriendlyErrorInfo(
                    title: "사진을 불러오지 못했어요",
                    message: "선택한 사진이 손상되었거나 지원하지 않는 형식이에요. 다른 사진을 선택해 주세요.",
                    isRetryable: false
                )
                triggerErrorShake()
                return
            }
            let prepared = try await MissionImageProcessor.shared.prepareForUpload(data: rawData)
            withAnimation(uiPopSpring) {
                preparedPhoto = prepared
            }
            haptics.playSelectionTick()
        } catch {
            errorInfo = AppErrorMapper.map(error, context: "사진 불러오기")
            triggerErrorShake()
        }
    }

    private func processCapturedImage(_ image: UIImage) async {
        isProcessingPhoto = true
        errorInfo = nil
        defer { isProcessingPhoto = false }

        do {
            let prepared = try await MissionImageProcessor.shared.prepareForUpload(image: image)
            withAnimation(uiPopSpring) {
                preparedPhoto = prepared
            }
            haptics.playSelectionTick()
        } catch {
            errorInfo = AppErrorMapper.map(error, context: "촬영 사진 처리")
            triggerErrorShake()
        }
    }

    private func submitVerification() async {
        guard
            let photo = preparedPhoto,
            let currentCoord = locationManager.gpsState.currentCoordinate
        else { return }

        isVerifying = true
        errorInfo = nil
        defer { isVerifying = false }

        let payload = MissionVerifyRequestPayload(
            missionId: target.mission.id.uuidString.lowercased(),
            roomId: target.mission.roomId.uuidString.lowercased(),
            placeId: target.mission.placeId,
            placeName: target.mission.placeName,
            placeCategory: target.mission.category.rawValue,
            isLargeVenue: target.isLargeVenue,
            missionDescription: target.mission.missionContent,
            currentLat: currentCoord.lat,
            currentLng: currentCoord.lng,
            targetLat: target.targetCoordinate.lat,
            targetLng: target.targetCoordinate.lng,
            imageBase64: photo.base64String,
            mimeType: "image/jpeg"
        )

        do {
            let rawResponse = try await verificationService.verifyMission(payload: payload)
            let evaluated = MissionSoftLockPolicy.evaluate(
                response: rawResponse,
                previousFailureCount: consecutiveAIFailureCount
            )
            let response = evaluated.resolvedResponse
            consecutiveAIFailureCount = evaluated.updatedFailureCount

            withAnimation(settleSpring) {
                verificationResult = response
            }

            if response.passed {
                celebrationTrigger += 1
                if response.softLockApplied {
                    haptics.playSoftLockPass()
                } else {
                    haptics.playMissionCelebration()
                }
                await onVerified(response, photo)
            } else {
                triggerErrorShake()
            }
        } catch {
            errorInfo = AppErrorMapper.map(error, context: "AI 사진 미션 인증")
            triggerErrorShake()
        }
    }

    private func triggerErrorShake() {
        haptics.playErrorShake()
        guard !reduceMotion else { return }

        withAnimation(.spring(response: 0.14, dampingFraction: 0.35)) {
            failureShakeOffset = -10
        }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.spring(response: 0.14, dampingFraction: 0.35)) {
                failureShakeOffset = 8
            }
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) {
                failureShakeOffset = 0
            }
        }
    }

    // MARK: - Spring Presets (explicit response & dampingFraction)

    private var uiPopSpring: Animation {
        reduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.35, dampingFraction: 0.6)
    }

    private var settleSpring: Animation {
        reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.42, dampingFraction: 0.68)
    }

    private func staggerAnimation(index: Int) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.46, dampingFraction: 0.80).delay(Double(index) * 0.06)
    }
}

// MARK: - 1. 대상 미션 요약 카드

private struct MissionTargetSummaryCard: View {
    let target: MissionVerificationTarget
    let onNavigate: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: target.mission.category.iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(target.mission.category.tintColor, in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(target.mission.placeName)
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text("\(target.mission.dayNumber)일차 · \(target.mission.stopOrder)번째 스팟")
                        .font(.caption.weight(.medium))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Button(action: onNavigate) {
                    Label("길찾기", systemImage: "location.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.tactileSelection)
                .accessibilityLabel("\(target.mission.placeName) 길찾기")
            }

            Text(target.mission.missionContent)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )

            HStack {
                Label(
                    target.isLargeVenue ? "대형 장소 허용 반경 \(target.allowedRadiusMeters)m" : "골목 권역 허용 반경 \(target.allowedRadiusMeters)m",
                    systemImage: "dot.radiowaves.left.and.right"
                )
                .font(.caption2.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)

                Spacer()
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }
}

// MARK: - 2. 1차 GPS 반경 확인 카드 (+ 위치 시뮬레이션 디버그 토글)

private struct GPSProximityCheckCard: View {
    let target: MissionVerificationTarget
    let gpsState: GPSVerificationState
    @Binding var isSimulationEnabled: Bool
    let gpsLockBounceTrigger: Int
    let onRefreshGPS: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("STEP 1")
                    .font(.caption2.weight(.bold).smallCaps())
                    .fontDesign(.rounded)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(statusTintColor, in: Capsule())

                Text("현장 GPS 반경 확인")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer()

                Button(action: onRefreshGPS) {
                    Label("다시 측정", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(gpsState == .checking)
            }

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(statusTintColor.opacity(0.14))
                        .frame(width: 44, height: 44)

                    Image(systemName: statusIconName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(statusTintColor)
                        .symbolEffect(.variableColor.iterative.reversing, isActive: gpsState == .checking)
                        .symbolEffect(.bounce, value: gpsLockBounceTrigger)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(statusHeadline)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)

                    Text(statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                if let meters = gpsState.distanceMeters {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(formatDistance(meters))
                            .font(.headline.weight(.bold))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: meters))
                            .foregroundStyle(statusTintColor)

                        Text("허용 \(target.allowedRadiusMeters)m")
                            .font(.caption2)
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if case .permissionDenied = gpsState,
               let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Link(destination: settingsURL) {
                    Label("설정에서 위치 권한 허용하기", systemImage: "gear")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }

            // 시뮬레이터 테스트용 '위치 시뮬레이션 허용' 디버그 토글
            HStack(spacing: 10) {
                Image(systemName: "location.viewfinder")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isSimulationEnabled ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("위치 시뮬레이션 허용")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)

                    Text("시뮬레이터 테스트용 · 목적지 반경 내 현장 도착 상태로 시뮬레이션")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Toggle("위치 시뮬레이션 허용", isOn: $isSimulationEnabled)
                    .labelsHidden()
                    .tint(Color.accentColor)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                Color(.tertiarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            if gpsState.isVerified {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.green.opacity(0.32), lineWidth: 1.5)
            }
        }
    }

    private var statusTintColor: Color {
        switch gpsState {
        case .withinRadius: .green
        case .outOfRange, .permissionDenied, .unavailable: .orange
        case .idle, .checking: .accentColor
        }
    }

    private var statusIconName: String {
        switch gpsState {
        case .withinRadius: "checkmark.circle.fill"
        case .outOfRange: "location.slash.fill"
        case .permissionDenied: "hand.raised.fill"
        case .unavailable: "exclamationmark.triangle.fill"
        case .idle, .checking: "location.fill"
        }
    }

    private var statusHeadline: String {
        switch gpsState {
        case .idle, .checking:
            return "현재 위치 반경 측정 중..."
        case .withinRadius(_, _, _, let simulated):
            return simulated ? "현장 도착 확인 (시뮬레이션)" : "현장 반경 내 도착 확인!"
        case .outOfRange:
            return "아직 목적지 반경 밖이에요"
        case .permissionDenied:
            return "위치 접근 권한이 꺼져 있어요"
        case .unavailable:
            return "현재 GPS 신호를 확인하지 못했어요"
        }
    }

    private var statusSubtitle: String {
        switch gpsState {
        case .idle, .checking:
            return "CoreLocation으로 목적지까지 직선 거리를 계산하고 있어요."
        case .withinRadius(_, let allowed, _, let simulated):
            return simulated
                ? "디버그 시뮬레이션 모드로 \(allowed)m 이내 도착이 확인되었어요."
                : "허용 반경 \(allowed)m 이내에 있어요. 이제 인증 사진을 올려주세요!"
        case .outOfRange(_, let allowed, _):
            return "반경 \(allowed)m 이내로 이동하거나 시뮬레이터에서는 아래 토글을 켜주세요."
        case .permissionDenied:
            return "설정에서 '앱을 사용하는 동안' 위치 권한을 허용하거나 시뮬레이션 토글을 켜주세요."
        case .unavailable(let reason):
            return reason
        }
    }

    private func formatDistance(_ meters: Double) -> String {
        if meters >= 1000 {
            return String(format: "%.1fkm", meters / 1000.0)
        }
        return "\(Int(meters.rounded()))m"
    }
}

// MARK: - 3. 2차 사진 선택 & 최대 768x768 리사이즈 프리뷰 카드

private struct PhotoSelectionCard: View {
    let isGPSVerified: Bool
    let preparedPhoto: PreparedMissionPhoto?
    let isProcessingPhoto: Bool
    @Binding var selectedPhotoItem: PhotosPickerItem?
    let onTapCamera: () -> Void
    let onClearPhoto: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("STEP 2")
                    .font(.caption2.weight(.bold).smallCaps())
                    .fontDesign(.rounded)
                    .foregroundStyle(isGPSVerified ? .white : Color(.secondaryLabel))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(isGPSVerified ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())

                Text("미션 인증 사진 선택")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(isGPSVerified ? .primary : .secondary)

                Spacer()

                if let preparedPhoto {
                    Text(preparedPhoto.formattedSizeBadge)
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.monospaced)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if isProcessingPhoto {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("최대 768×768px로 리사이징·압축 중...")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 180)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            } else if let preparedPhoto {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: preparedPhoto.previewImage)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            // Photographic card diagonal gloss (softLight)
                            LinearGradient(
                                colors: [.white.opacity(0.18), .clear],
                                startPoint: .topLeading,
                                endPoint: .center
                            )
                            .blendMode(.softLight)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .allowsHitTesting(false)
                        }

                    Button(action: onClearPhoto) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.black.opacity(0.62), in: Circle())
                    }
                    .padding(10)
                    .accessibilityLabel("선택한 사진 지우기")
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "camera.viewfinder")
                        .font(.largeTitle)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isGPSVerified ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)

                    Text(isGPSVerified ? "현장 사진을 촬영하거나 보관함에서 선택해 주세요" : "GPS 반경 확인이 완료되면 사진을 올릴 수 있어요")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Text("업로드 전 최대 768×768px로 자동 리사이징·압축됩니다")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 140)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }

            HStack(spacing: 10) {
                Button(action: onTapCamera) {
                    Label("카메라 촬영", systemImage: "camera.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isGPSVerified ? Color.accentColor : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            isGPSVerified ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.tactileSelection)
                .disabled(!isGPSVerified || isProcessingPhoto)

                PhotosPicker(
                    selection: $selectedPhotoItem,
                    matching: .images,
                    photoLibrary: .shared()
                ) {
                    Label("사진 보관함", systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isGPSVerified ? Color.accentColor : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(
                            isGPSVerified ? Color.accentColor.opacity(0.12) : Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.tactileSelection)
                .disabled(!isGPSVerified || isProcessingPhoto)
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .opacity(isGPSVerified ? 1.0 : 0.72)
    }
}

// MARK: - 4. AI 인증 실패 & 소프트 락 안내 피드백 카드

private struct VerificationFeedbackCard: View {
    let result: MissionVerifyResponse

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)

                Text(result.verificationStage == .gpsFailed ? "GPS 거리 재확인 필요" : "AI 판별 한 번 더 도전해 볼까요?")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer()

                if result.gpsVerified {
                    Text("시도 \(result.failureCount)/3")
                        .font(.caption2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
            }

            Text(result.comment)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            if result.gpsVerified {
                HStack(spacing: 6) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text(
                        result.failureCount >= 2
                            ? "다음 3회차 제출에서는 현장 GPS를 신뢰해 자동 통과 처리돼요!"
                            : "AI 판별이 2회 연속 실패하면 3회차에는 신뢰 통과로 자동 인증돼요."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.orange.opacity(0.09),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        }
    }
}

// MARK: - 5. 인증 통과 축하 카드 (스프링 팝 + AI 한 줄 코멘트)

private struct VerificationPassedCard: View {
    let result: MissionVerifyResponse
    let photo: PreparedMissionPhoto?
    let celebrationTrigger: Int
    let onDone: () -> Void

    @State private var badgePopped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.14))
                    .frame(width: 78, height: 78)
                    .scaleEffect(badgePopped ? 1.0 : 0.65)

                Image(systemName: result.softLockApplied ? "checkmark.seal.fill" : "checkmark.circle.fill")
                    .font(.system(size: 46))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.green)
                    .symbolEffect(.bounce, value: celebrationTrigger)
                    .scaleEffect(badgePopped ? 1.0 : 0.55)
                    .accessibilityHidden(true)
            }
            .animation(
                reduceMotion
                    ? .easeOut(duration: 0.16)
                    : .spring(response: 0.35, dampingFraction: 0.5),
                value: badgePopped
            )

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text(result.softLockApplied ? "현장 신뢰 통과 완료!" : "미션 인증 통과!")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    if result.softLockApplied {
                        Text("3회차 자동 통과")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.green.opacity(0.14), in: Capsule())
                    }
                }

                Text("“\(result.comment)”")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }

            if let photo {
                Image(uiImage: photo.previewImage)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        LinearGradient(
                            colors: [.white.opacity(0.16), .clear],
                            startPoint: .topLeading,
                            endPoint: .center
                        )
                        .blendMode(.softLight)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
            }

            Label("동행자 전원의 실시간 미션 보드에 완료 반영되었어요", systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)

            Button(action: onDone) {
                Text("미션 보드로 돌아가기")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.green, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.tactileSelection)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.green.opacity(0.32), lineWidth: 1.5)
        }
        .onAppear {
            badgePopped = true
        }
    }
}

// MARK: - Preview

#Preview("현장 미션 인증 시트 (라이트)") {
    let sampleSession = PreviewRoomService.sampleSession()
    let mission = sampleSession.missions[1]
    let stop = sampleSession.room.itinerary.days.first?.stops.first(where: { $0.place.id == mission.placeId })
    MissionVerificationSheet(
        target: MissionVerificationTarget(mission: mission, stopDetail: stop),
        verificationService: PreviewMissionVerificationService(shouldPass: true),
        onVerified: { _, _ in }
    )
}

#Preview("현장 미션 인증 시트 (다크)") {
    let sampleSession = PreviewRoomService.sampleSession()
    let mission = sampleSession.missions[1]
    let stop = sampleSession.room.itinerary.days.first?.stops.first(where: { $0.place.id == mission.placeId })
    MissionVerificationSheet(
        target: MissionVerificationTarget(mission: mission, stopDetail: stop),
        verificationService: PreviewMissionVerificationService(shouldPass: true),
        onVerified: { _, _ in }
    )
    .preferredColorScheme(.dark)
}

import SwiftUI

enum JoinRoomInputMode: String, CaseIterable, Identifiable {
    case code
    case qrScan

    var id: String { rawValue }

    var title: String {
        switch self {
        case .code: "6자리 코드"
        case .qrScan: "QR 스캔"
        }
    }

    var iconName: String {
        switch self {
        case .code: "number.square.fill"
        case .qrScan: "qrcode.viewfinder"
        }
    }
}

/// 초기 화면 상단 [초대 코드로 방 입장하기] 및 커스텀 URL 스킴(`travelmission://join?code=XXXXXX`)에서 열리는 방 합류 시트.
struct JoinRoomSheet: View {
    let roomService: any RoomServicing
    let onJoined: (RoomSession) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("travelMission.memberNickname") private var savedNickname: String = ""

    @State private var inputMode: JoinRoomInputMode = .code
    @State private var inviteCode: String
    @State private var nickname: String = ""
    @State private var isJoining = false
    @State private var errorMessage: String?
    @State private var shakeTrigger = 0

    @FocusState private var focusedField: FocusField?
    @Namespace private var modeNamespace

    private let haptics = HapticsManager.shared

    private enum FocusField: Hashable {
        case inviteCode
        case nickname
    }

    init(
        prefilledCode: String? = nil,
        roomService: any RoomServicing = CompanionRoomService.shared,
        onJoined: @escaping (RoomSession) -> Void
    ) {
        self.roomService = roomService
        self.onJoined = onJoined
        self.inviteCode = prefilledCode.map(TravelRoom.sanitizeInviteCode) ?? ""
    }

    private var sanitizedCode: String {
        TravelRoom.sanitizeInviteCode(inviteCode)
    }

    private var canJoin: Bool {
        sanitizedCode.count == 6
            && !nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isJoining
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    modeSegmentedControl

                    if inputMode == .code {
                        codeInputSection
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
                    } else {
                        qrScannerSection
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.97).combined(with: .opacity))
                    }

                    nicknameSection

                    if let errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .accessibilityHidden(true)

                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            Color.red.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("초대 코드로 방 입장")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") {
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Button {
                        Task { await performJoin() }
                    } label: {
                        HStack(spacing: 8) {
                            if isJoining {
                                ProgressView()
                                    .tint(.white)
                                    .controlSize(.small)
                                Text("방 연결 중...")
                                    .font(.headline)
                            } else {
                                Text("미션 보드 입장하기")
                                    .font(.headline)
                                Image(systemName: "arrow.right")
                                    .font(.subheadline.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: 540)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(
                            canJoin ? Color.accentColor : Color(.quaternaryLabel),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                    }
                    .buttonStyle(.tactileSelection)
                    .disabled(!canJoin)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 10)
                .background(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color(.separator).opacity(0.45))
                        .frame(height: 0.5)
                }
            }
            .onAppear {
                if nickname.isEmpty {
                    nickname = savedNickname.isEmpty ? "동행자" : savedNickname
                }
                if inviteCode.isEmpty {
                    focusedField = .inviteCode
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    // MARK: - 코드 입력 / QR 스캔 세그먼트

    private var modeSegmentedControl: some View {
        HStack(spacing: 4) {
            ForEach(JoinRoomInputMode.allCases) { mode in
                let isSelected = inputMode == mode
                Button {
                    haptics.playSelectionTick()
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.34, dampingFraction: 0.74)) {
                        inputMode = mode
                        errorMessage = nil
                    }
                    if mode == .qrScan {
                        focusedField = nil
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode.iconName)
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(mode.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                                .matchedGeometryEffect(id: "joinModeThumb", in: modeNamespace)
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
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    // MARK: - 6자리 초대 코드 입력 카드

    private var codeInputSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("6자리 방 코드 입력")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Text("동행자에게 공유받은 영문·숫자 6자리를 입력해 주세요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // 6칸 비주얼 슬롯 + 숨겨진 실제 TextField (키보드 입력·붙여넣기 완벽 지원)
            ZStack {
                TextField("예: SEOUL1", text: $inviteCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .focused($focusedField, equals: .inviteCode)
                    .opacity(0.02)
                    .frame(height: 56)
                    .onChange(of: inviteCode) { _, newValue in
                        let clean = TravelRoom.sanitizeInviteCode(newValue)
                        if clean != newValue {
                            inviteCode = clean
                        }
                        if errorMessage != nil {
                            errorMessage = nil
                        }
                    }

                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { index in
                        let chars = Array(sanitizedCode)
                        let charText = index < chars.count ? String(chars[index]) : ""
                        let isActiveSlot = focusedField == .inviteCode && index == min(chars.count, 5)

                        Text(charText)
                            .font(.title2.weight(.bold))
                            .fontDesign(.monospaced)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(
                                Color(.tertiarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(
                                        isActiveSlot ? Color.accentColor : Color(.separator).opacity(0.35),
                                        lineWidth: isActiveSlot ? 2 : 1
                                    )
                            }
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                focusedField = .inviteCode
            }
            .keyframeAnimator(initialValue: CGFloat.zero, trigger: shakeTrigger) { [reduceMotion] content, value in
                content.offset(x: reduceMotion ? 0 : value)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(-10, duration: 0.06)
                    SpringKeyframe(10, duration: 0.06)
                    SpringKeyframe(-7, duration: 0.06)
                    SpringKeyframe(5, duration: 0.06)
                    SpringKeyframe(0, duration: 0.08)
                }
            }

            if !roomService.isSupabaseConfigured {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)

                    Text("로컬 Mock 체험 코드:")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        haptics.playSelectionTick()
                        inviteCode = MockRoomStore.demoInviteCode
                    } label: {
                        Text(MockRoomStore.demoInviteCode)
                            .font(.caption.weight(.bold))
                            .fontDesign(.monospaced)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.tactileSelection)

                    Spacer()
                }
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    // MARK: - QR 스캔 섹션

    private var qrScannerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("초대 QR 코드 스캔")
                .font(.headline)
                .foregroundStyle(.primary)

            QRCodeScannerView(isMockMode: !roomService.isSupabaseConfigured) { detectedCode in
                haptics.playCopyConfirm()
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.78)) {
                    inviteCode = detectedCode
                    inputMode = .code
                    errorMessage = nil
                }
            }
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    // MARK: - 닉네임 입력

    private var nicknameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("내 닉네임")
                .font(.headline)
                .foregroundStyle(.primary)

            TextField("동행자에게 보일 이름 (예: 지민)", text: $nickname)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .nickname)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )

            Text("미션을 완료하면 동행자 화면에 이 닉네임으로 실시간 표시됩니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    // MARK: - Join Action

    private func performJoin() async {
        guard canJoin else { return }
        focusedField = nil
        isJoining = true
        errorMessage = nil
        defer { isJoining = false }

        let cleanedName = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        savedNickname = cleanedName

        do {
            let joinedSession = try await roomService.joinRoom(
                inviteCode: sanitizedCode,
                nickname: cleanedName
            )
            haptics.playSuccessConfirm()
            dismiss()
            onJoined(joinedSession)
        } catch {
            haptics.playErrorShake()
            shakeTrigger += 1
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.35, dampingFraction: 0.72)) {
                errorMessage = error.localizedDescription
            }
        }
    }
}

#Preview("방 입장 시트") {
    JoinRoomSheet(
        prefilledCode: nil,
        roomService: PreviewRoomService(),
        onJoined: { _ in }
    )
}

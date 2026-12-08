import SwiftUI
import UIKit

/// 방 생성 직후 및 미션 보드 상단에서 띄우는 동행자 초대 시트.
/// CoreImage QR코드 + 복사 가능한 6자리 초대 코드 + iOS 커스텀 URL 스킴 공유 버튼을 제공합니다.
struct RoomInviteSheet: View {
    let session: RoomSession
    let primaryActionTitle: String?
    let onPrimaryAction: (() -> Void)?
    let onHostProxyAction: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copiedCode = false
    @State private var copiedLink = false
    @State private var appeared = false

    private let haptics = HapticsManager.shared

    init(
        session: RoomSession,
        primaryActionTitle: String? = "실시간 미션 보드 입장하기",
        onPrimaryAction: (() -> Void)? = nil,
        onHostProxyAction: (() -> Void)? = nil
    ) {
        self.session = session
        self.primaryActionTitle = primaryActionTitle
        self.onPrimaryAction = onPrimaryAction
        self.onHostProxyAction = onHostProxyAction
    }

    private var showsHostProxyOption: Bool {
        session.room.itinerary.partySize.isMultiPerson && onHostProxyAction != nil
    }

    private var qrImage: UIImage? {
        QRCodeGenerator.makeQRCodeImage(
            from: session.room.inviteURLString,
            scale: max(displayScale * 4, 8)
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerBadgeSection
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 12)
                        .animation(entranceSpring(delay: 0.03), value: appeared)

                    qrCardSection
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 16)
                        .animation(entranceSpring(delay: 0.08), value: appeared)

                    inviteCodeSection
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 16)
                        .animation(entranceSpring(delay: 0.14), value: appeared)

                    shareLinkSection
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 16)
                        .animation(entranceSpring(delay: 0.20), value: appeared)
                }
                .frame(maxWidth: 540)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("동행자 초대하기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") {
                        dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if primaryActionTitle != nil && onPrimaryAction != nil || showsHostProxyOption {
                    VStack(spacing: 10) {
                        if let primaryActionTitle, let onPrimaryAction {
                            Button {
                                haptics.playSuccessConfirm()
                                dismiss()
                                onPrimaryAction()
                            } label: {
                                HStack(spacing: 8) {
                                    Text(primaryActionTitle)
                                        .font(.headline)
                                    Image(systemName: "arrow.right")
                                        .font(.subheadline.weight(.semibold))
                                        .accessibilityHidden(true)
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: 540)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .background(
                                    Color.accentColor,
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                                )
                            }
                            .buttonStyle(.tactileSelection)
                        }

                        if showsHostProxyOption, let onHostProxyAction {
                            HostProxyModeEntryButton {
                                haptics.playSuccessConfirm()
                                dismiss()
                                onHostProxyAction()
                            }
                        }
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
            }
            .onAppear {
                appeared = true
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    // MARK: - 상단 권역 & 연동 배지

    private var headerBadgeSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(session.connectionMode == .supabaseLive ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)

                Text(session.connectionMode.badgeTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemGroupedBackground), in: Capsule())

            Text("\(session.room.regionName) 동행 방이 열렸어요")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text("QR 코드 스캔, 6자리 코드 입력, 또는 초대 링크 공유로\n동행자와 실시간 미션 보드를 함께 진행하세요.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - CoreImage QR 코드 카드

    private var qrCardSection: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.white)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 4)

                if let qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(18)
                        .accessibilityLabel("동행자 방 초대 QR 코드, 방 코드 \(session.room.inviteCode)")
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: 64))
                        .foregroundStyle(.black)
                }
            }
            .frame(width: 210, height: 210)

            HStack(spacing: 6) {
                Image(systemName: "camera.viewfinder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text("카메라 또는 앱 내 QR 스캐너로 바로 입장")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
    }

    // MARK: - 복사 가능한 6자리 방 코드

    private var inviteCodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("6자리 초대 코드")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(session.missions.count)개 미션 준비됨")
                    .font(.caption2.weight(.semibold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
            }

            HStack(spacing: 8) {
                ForEach(Array(session.room.inviteCode.enumerated()), id: \.offset) { _, character in
                    Text(String(character))
                        .font(.title2.weight(.bold))
                        .fontDesign(.monospaced)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            Color(.tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("초대 코드 \(session.room.inviteCode.map(String.init).joined(separator: " "))")

            Button {
                copyInviteCode()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: copiedCode ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)

                    Text(copiedCode ? "초대 코드가 복사되었어요" : "6자리 방 코드 복사하기")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(copiedCode ? Color.green : Color.accentColor)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    (copiedCode ? Color.green : Color.accentColor).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    // MARK: - iOS 커스텀 URL 스킴 공유

    private var shareLinkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("초대 링크 공유")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text(session.room.inviteURLString)
                    .font(.caption.weight(.medium))
                    .fontDesign(.monospaced)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        Color(.tertiarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )

                Button {
                    copyInviteLink()
                } label: {
                    Image(systemName: copiedLink ? "checkmark" : "link")
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(copiedLink ? .green : Color.accentColor)
                        .frame(width: 38, height: 38)
                        .background(
                            (copiedLink ? Color.green : Color.accentColor).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                }
                .buttonStyle(.tactileSelection)
                .accessibilityLabel("초대 링크 복사")
            }

            ShareLink(
                item: session.room.inviteURL,
                subject: Text("[\(session.room.regionName)] Gallae 동행자 초대"),
                message: Text(
                    "\(session.room.regionName) 여행 미션 보드에 초대할게요! 초대 코드: \(session.room.inviteCode) (\(session.room.inviteURLString))"
                )
            ) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    Text("초대 링크 공유하기")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
            }
            .buttonStyle(.tactileSelection)
        }
        .padding(16)
        .background(
            Color(.secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }

    // MARK: - Actions

    private func copyInviteCode() {
        UIPasteboard.general.string = session.room.inviteCode
        haptics.playCopyConfirm()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.65)) {
            copiedCode = true
        }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.easeOut(duration: 0.2)) {
                copiedCode = false
            }
        }
    }

    private func copyInviteLink() {
        UIPasteboard.general.string = session.room.inviteURLString
        haptics.playCopyConfirm()
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.35, dampingFraction: 0.65)) {
            copiedLink = true
        }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.easeOut(duration: 0.2)) {
                copiedLink = false
            }
        }
    }

    private func entranceSpring(delay: Double) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.16)
            : .spring(response: 0.48, dampingFraction: 0.80).delay(delay)
    }
}

// MARK: - 동행자 앱 미설치 시 방장 대표 기록 모드 보조 버튼

private struct HostProxyModeEntryButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text("동행자가 앱이 없나요? 방장이 대표로 기록하기")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
            }
        }
        .buttonStyle(.tactileSelection)
        .accessibilityLabel("동행자가 앱이 없나요? 방장이 대표로 기록하기")
        .accessibilityHint("초대 코드와 QR 공유 대기를 건너뛰고 대표 기록 모드로 즉시 미션 보드에 입장합니다")
    }
}

#Preview("초대 시트 (2인 이상 · 대표 기록 버튼 포함)") {
    RoomInviteSheet(
        session: PreviewRoomService.sampleSession(),
        primaryActionTitle: "실시간 미션 보드 입장하기",
        onPrimaryAction: {},
        onHostProxyAction: {}
    )
}

#Preview("초대 시트 (다크)") {
    RoomInviteSheet(
        session: PreviewRoomService.sampleSession(),
        primaryActionTitle: nil,
        onPrimaryAction: nil
    )
    .preferredColorScheme(.dark)
}

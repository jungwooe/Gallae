import AVFoundation
import SwiftUI
import UIKit

/// AVFoundation 기반 QR 코드 스캐너 (시뮬레이터 및 카메라 미허용 환경에서는 안내 UI + Mock 체험 제공)
struct QRCodeScannerView: View {
    let isMockMode: Bool
    let onDetectedCode: (String) -> Void

    @State private var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var isCameraAvailable: Bool = AVCaptureDevice.default(for: .video) != nil
    @State private var isScanBeamAtBottom = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if isCameraAvailable && authorizationStatus == .authorized {
                CameraQRPreviewRepresentable(onCodeDetected: onDetectedCode)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        scannerReticleOverlay
                    }
            } else {
                fallbackView
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 270)
        .task {
            if isCameraAvailable && authorizationStatus == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                authorizationStatus = granted ? .authorized : .denied
            }
        }
    }

    private var scannerReticleOverlay: some View {
        GeometryReader { geo in
            let boxSize = min(geo.size.width, geo.size.height) * 0.62
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.22), lineWidth: 1)

                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    .frame(width: boxSize, height: boxSize)
                    .overlay(alignment: .top) {
                        if !reduceMotion {
                            Rectangle()
                                .fill(
                                    LinearGradient(
                                        colors: [.clear, Color.accentColor.opacity(0.9), .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(height: 2.5)
                                .padding(.horizontal, 10)
                                .offset(y: isScanBeamAtBottom ? boxSize - 14 : 12)
                                .animation(
                                    .easeInOut(duration: 1.6).repeatForever(autoreverses: true),
                                    value: isScanBeamAtBottom
                                )
                        }
                    }
                    .onAppear {
                        isScanBeamAtBottom = true
                    }

                VStack {
                    Spacer()
                    Text("동행자의 초대 QR 코드를 사각형 안에 맞춰 주세요")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 14)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var fallbackView: some View {
        VStack(spacing: 12) {
            Image(systemName: isCameraAvailable ? "camera.badge.ellipsis" : "qrcode.viewfinder")
                .font(.largeTitle)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(isCameraAvailable ? "카메라 접근 권한이 필요합니다" : "카메라를 사용할 수 없는 환경입니다")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(
                    isCameraAvailable
                        ? "설정에서 카메라 권한을 허용하거나 6자리 초대 코드를 직접 입력해 주세요."
                        : "카메라를 사용할 수 없는 환경에서는 6자리 코드를 입력하거나 아래 체험용 QR로 입장해 보세요."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            }

            if isMockMode {
                Button {
                    onDetectedCode(MockRoomStore.demoInviteCode)
                } label: {
                    Label("체험용 QR로 입장 (\(MockRoomStore.demoInviteCode))", systemImage: "qrcode")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.tactileSelection)
                .padding(.top, 4)
            } else if isCameraAvailable, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Link("설정에서 카메라 허용하기", destination: settingsURL)
                    .font(.caption.weight(.semibold))
                    .padding(.top, 2)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Color(.tertiarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
    }
}

// MARK: - AVFoundation Camera Preview Bridge

private struct CameraQRPreviewRepresentable: UIViewControllerRepresentable {
    let onCodeDetected: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onCodeDetected = onCodeDetected
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.onCodeDetected = onCodeDetected
    }
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeDetected: ((String) -> Void)?

    private let captureSession = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasDetectedCode = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasDetectedCode = false
        startSessionIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSessionIfNeeded()
    }

    private func configureSession() {
        guard
            let videoDevice = AVCaptureDevice.default(for: .video),
            let videoInput = try? AVCaptureDeviceInput(device: videoDevice),
            captureSession.canAddInput(videoInput)
        else { return }

        captureSession.addInput(videoInput)

        let metadataOutput = AVCaptureMetadataOutput()
        guard captureSession.canAddOutput(metadataOutput) else { return }
        captureSession.addOutput(metadataOutput)

        metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
        metadataOutput.metadataObjectTypes = [.qr]

        let preview = AVCaptureVideoPreviewLayer(session: captureSession)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        previewLayer = preview
    }

    private func startSessionIfNeeded() {
        let session = captureSession
        DispatchQueue.global(qos: .userInitiated).async {
            if !session.isRunning {
                session.startRunning()
            }
        }
    }

    private func stopSessionIfNeeded() {
        let session = captureSession
        DispatchQueue.global(qos: .userInitiated).async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard
            let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
            let rawValue = readable.stringValue,
            let code = TravelRoom.extractInviteCode(fromScannedPayload: rawValue)
        else { return }

        Task { @MainActor [weak self] in
            guard let self, !self.hasDetectedCode else { return }
            self.hasDetectedCode = true
            self.stopSessionIfNeeded()
            self.onCodeDetected?(code)
        }
    }
}

#Preview("QR 스캐너 폴백") {
    QRCodeScannerView(isMockMode: true) { _ in }
        .padding()
}

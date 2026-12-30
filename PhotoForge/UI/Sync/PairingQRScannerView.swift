import AVFoundation
import SwiftUI
import UIKit

struct PairingQRScannerSheet: View {
    let onScanned: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var isTorchOn = false
    @State private var scannerError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if authorizationStatus == .authorized {
                    if let scannerError {
                        fallbackView(
                            symbol: "camera.metering.unknown",
                            title: "Camera Unavailable",
                            message: scannerError
                        )
                    } else {
                        QRScannerRepresentable(
                            isTorchOn: $isTorchOn,
                            onScanned: { payload in
                                onScanned(payload)
                                dismiss()
                            },
                            onError: { err in
                                scannerError = err
                            }
                        )
                        .ignoresSafeArea()

                        viewfinderOverlay
                    }
                } else if authorizationStatus == .notDetermined {
                    VStack(spacing: 14) {
                        ProgressView().tint(.white)
                        Text("Requesting Camera Access…")
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .task {
                        let granted = await AVCaptureDevice.requestAccess(for: .video)
                        authorizationStatus = granted ? .authorized : .denied
                    }
                } else {
                    fallbackView(
                        symbol: "camera.fill",
                        title: "Camera Permission Needed",
                        message: "Allow camera access in Settings → PhotoForge to scan pairing QR codes, or paste the pairing payload manually."
                    )
                }
            }
            .navigationTitle("Scan Pairing QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                if authorizationStatus == .authorized && scannerError == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            isTorchOn.toggle()
                        } label: {
                            Image(systemName: isTorchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                        }
                    }
                }
            }
        }
    }

    private var viewfinderOverlay: some View {
        VStack(spacing: 20) {
            Spacer()
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Theme.accent, lineWidth: 3)
                .frame(width: 240, height: 240)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text("Point at the QR code shown on your other device's Catalog Sync screen.")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
                .background(Color.black.opacity(0.65), in: Capsule())
            Spacer()
        }
        .padding()
    }

    private func fallbackView(symbol: String, title: String, message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 38))
                .foregroundStyle(Theme.accent)
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
        }
    }
}

private struct QRScannerRepresentable: UIViewControllerRepresentable {
    @Binding var isTorchOn: Bool
    let onScanned: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onScanned = onScanned
        vc.onError = onError
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.setTorch(enabled: isTorchOn)
    }
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onScanned: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.tapelessbus.photoforge.qr-scanner")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var captureDevice: AVCaptureDevice?
    private var lastRequestedTorch: Bool?
    private var isConfigured = false
    private var isViewVisible = false
    private var hasDeliveredCode = false
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?

    deinit {
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        let session = self.session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        self.previewLayer = layer

        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.pauseSession()
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isViewVisible, !self.hasDeliveredCode else { return }
            self.startSessionIfNeeded()
        }

        sessionQueue.async { [weak self] in
            self?.configureSessionOnQueue()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isViewVisible = true
        hasDeliveredCode = false
        startSessionIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewVisible = false
        setTorch(enabled: false)
        pauseSession()
    }

    private func startSessionIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSessionOnQueue()
            }
            guard self.isConfigured, !self.session.isRunning else { return }
            self.session.startRunning()
        }
    }

    private func pauseSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
        }
    }

    private func configureSessionOnQueue() {
        guard !isConfigured else { return }
        guard let device = AVCaptureDevice.default(for: .video) else {
            DispatchQueue.main.async { [weak self] in
                self?.onError?("No camera is available on this device. Paste the pairing payload instead.")
            }
            return
        }

        do {
            session.beginConfiguration()
            defer { session.commitConfiguration() }

            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                DispatchQueue.main.async { [weak self] in
                    self?.onError?("Could not open camera input.")
                }
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                DispatchQueue.main.async { [weak self] in
                    self?.onError?("Could not configure QR metadata scanner.")
                }
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]

            self.captureDevice = device
            self.isConfigured = true
        } catch {
            let message = error.localizedDescription
            DispatchQueue.main.async { [weak self] in
                self?.onError?(message)
            }
        }
    }

    func setTorch(enabled: Bool) {
        guard lastRequestedTorch != enabled else { return }
        lastRequestedTorch = enabled
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let device = self.captureDevice ?? AVCaptureDevice.default(for: .video)
            self.captureDevice = device
            guard let device, device.hasTorch else { return }
            let targetMode: AVCaptureDevice.TorchMode = enabled ? .on : .off
            guard device.torchMode != targetMode else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = targetMode
                device.unlockForConfiguration()
            } catch {
                // Ignore transient torch lock errors
            }
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !hasDeliveredCode else { return }
        for object in metadataObjects {
            if let readable = object as? AVMetadataMachineReadableCodeObject,
               readable.type == .qr,
               let value = readable.stringValue,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                hasDeliveredCode = true
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                sessionQueue.async { [weak self] in
                    self?.session.stopRunning()
                }
                onScanned?(value)
                return
            }
        }
    }
}

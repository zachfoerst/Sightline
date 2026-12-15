import AVFoundation
import SwiftUI
import UIKit

private final class CaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
}

struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let controller = QRScannerViewController()
        controller.onCode = onCode
        return controller
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?

    private let sessionBox = CaptureSessionBox()
    private var session: AVCaptureSession { sessionBox.session }
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var handled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard granted else { return }
            Task { @MainActor in
                self?.configureSession()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let box = sessionBox
        DispatchQueue.global(qos: .userInitiated).async {
            if box.session.isRunning {
                box.session.stopRunning()
            }
        }
    }

    private func configureSession() {
        guard previewLayer == nil,
              let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            return
        }

        session.beginConfiguration()
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }
        }
        session.commitConfiguration()

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        previewLayer = preview

        let box = sessionBox
        DispatchQueue.global(qos: .userInitiated).async {
            box.session.startRunning()
        }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        var scannedCode: String?
        for object in metadataObjects {
            if let readable = object as? AVMetadataMachineReadableCodeObject,
               readable.type == .qr,
               let value = readable.stringValue {
                scannedCode = value
                break
            }
        }
        guard let scannedCode else { return }
        Task { @MainActor [weak self] in
            self?.handleScannedCode(scannedCode)
        }
    }

    @MainActor
    private func handleScannedCode(_ code: String) {
        guard !handled else { return }
        handled = true
        let box = sessionBox
        DispatchQueue.global(qos: .userInitiated).async {
            if box.session.isRunning {
                box.session.stopRunning()
            }
        }
        onCode?(code)
    }
}

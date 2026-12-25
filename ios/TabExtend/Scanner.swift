import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import TabExtendKit
import Vision

/// Scans the QR code the computer shows. Anything that is not a TabExtend
/// pairing link is ignored.
struct ScannerView: UIViewControllerRepresentable {
    var found: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController()
        controller.found = found
        return controller
    }

    func updateUIViewController(_ controller: ScannerController, context: Context) {}
}

final class ScannerController: UIViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    var found: ((String) -> Void)?
    private let capture = AVCaptureSession()
    private let queue = DispatchQueue(label: "tabextend.scanner")
    private let hint = UILabel()
    private var preview: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    /// Only touched on `queue`.
    private nonisolated(unsafe) var done = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        hint.text = "Point the camera at the QR code in TabExtend on your computer"
        hint.textColor = .white
        hint.numberOfLines = 0
        hint.textAlignment = .center
        hint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            hint.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            hint.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor in
                if granted {
                    self?.startCamera()
                } else {
                    self?.hint.text = "Allow camera access in Settings to scan, or paste the pairing link instead."
                }
            }
        }
    }

    private func startCamera() {
        guard
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: camera), capture.canAddInput(input)
        else {
            hint.text = "No camera here. Paste the pairing link instead."
            return
        }
        capture.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if capture.canAddOutput(output) { capture.addOutput(output) }
        let preview = AVCaptureVideoPreviewLayer(session: capture)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.insertSublayer(preview, at: 0)
        self.preview = preview
        let rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
        rotationObservation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
            [weak preview] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async { preview?.connection?.videoRotationAngle = angle }
        }
        self.rotation = rotation
        nonisolated(unsafe) let session = capture
        queue.async { session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        nonisolated(unsafe) let session = capture
        queue.async { session.stopRunning() }
    }

    nonisolated func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard !done, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        // The terminal draws the code light-on-dark; try both ways round.
        let invert = CIFilter.colorInvert()
        invert.inputImage = image
        guard let link = Self.link(in: image) ?? invert.outputImage.flatMap(Self.link(in:)) else { return }
        done = true
        DispatchQueue.main.async { [weak self] in self?.found?(link) }
    }

    private nonisolated static func link(in image: CIImage) -> String? {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(ciImage: image).perform([request])
        return request.results?.lazy.compactMap(\.payloadStringValue).first { PairingLink($0) != nil }
    }
}

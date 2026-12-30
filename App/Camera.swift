import AVFoundation
import SwiftUI
import UIKit

/// Records slow-motion video (up to 240 fps) with the back camera.
final class CameraController: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "motionlab.camera")
    private var device: AVCaptureDevice?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private var timer: Timer?
    private var configured = false

    @Published var isRecording = false
    @Published var activeFPS: Double = 0
    @Published var formatLabel = ""
    @Published var errorMessage: String?
    @Published var elapsed: TimeInterval = 0

    var onFinished: ((URL) -> Void)?

    func start(targetFPS: Double) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                DispatchQueue.main.async {
                    self.errorMessage = "Permita o acesso à câmera em Ajustes > Privacidade > Câmera > MotionLab."
                }
                return
            }
            self.queue.async { self.configure(targetFPS: targetFPS) }
        }
    }

    private func configure(targetFPS: Double) {
        if configured {
            if !session.isRunning { session.startRunning() }
            return
        }
        session.beginConfiguration()
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.errorMessage = "Câmera traseira indisponível." }
            return
        }
        session.addInput(input)
        if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
        session.commitConfiguration()

        let fps = applyBestFormat(camera, targetFPS: targetFPS)
        configured = true
        session.startRunning()
        DispatchQueue.main.async {
            self.device = camera
            self.activeFPS = fps
            self.setupRotation()
        }
    }

    /// Picks the format with the highest frame rate up to the target, preferring 1080p.
    private func applyBestFormat(_ camera: AVCaptureDevice, targetFPS: Double) -> Double {
        var bestFormat: AVCaptureDevice.Format?
        var bestRate = 0.0
        var bestWidth: Int32 = 0
        for format in camera.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width <= 1920 else { continue }
            let maxRate = format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 0
            let rate = min(maxRate, targetFPS)
            if bestFormat == nil || rate > bestRate || (rate == bestRate && dims.width > bestWidth) {
                bestFormat = format
                bestRate = rate
                bestWidth = dims.width
            }
        }
        guard let format = bestFormat, bestRate > 0 else { return 0 }
        do {
            try camera.lockForConfiguration()
            camera.activeFormat = format
            let duration = CMTime(value: 1, timescale: CMTimeScale(bestRate.rounded()))
            camera.activeVideoMinFrameDuration = duration
            camera.activeVideoMaxFrameDuration = duration
            camera.unlockForConfiguration()
        } catch {
            return 0
        }
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        DispatchQueue.main.async { self.formatLabel = "\(dims.width)×\(dims.height)" }
        return bestRate
    }

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        setupRotation()
    }

    /// Keeps preview and recording level with the horizon whichever way the phone is held.
    private func setupRotation() {
        guard rotationCoordinator == nil, let device, let previewLayer else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak previewLayer] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                if let connection = previewLayer?.connection, connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
            }
        }
    }

    func startRecording() {
        let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture
        queue.async {
            guard !self.movieOutput.isRecording else { return }
            if let angle, let connection = self.movieOutput.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("rec-\(UUID().uuidString).mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async {
                self.isRecording = true
                self.elapsed = 0
                let started = Date()
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                    self?.elapsed = Date().timeIntervalSince(started)
                }
            }
        }
    }

    func stopRecording() {
        queue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
        }
    }

    func stopSession() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        var success = error == nil
        if let nsError = error as NSError?, let finished = nsError.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool {
            success = finished
        }
        DispatchQueue.main.async {
            self.isRecording = false
            self.timer?.invalidate()
            self.timer = nil
            if success {
                self.onFinished?(outputFileURL)
            } else {
                self.errorMessage = "A gravação falhou: \(error?.localizedDescription ?? "erro desconhecido")"
            }
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var onLayer: (AVCaptureVideoPreviewLayer) -> Void

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        onLayer(view.previewLayer)
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

struct RecorderView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraController()
    @AppStorage(AppSettings.recordFPSKey) private var recordFPS: Double = 240
    let onVideo: (URL) -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: camera.session) { camera.attachPreview($0) }
                .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack {
                    Button {
                        camera.stopSession()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .padding(12)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    Text(camera.activeFPS > 0 ? "\(Int(camera.activeFPS)) fps · \(camera.formatLabel)" : "Preparando a câmera…")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }

                Spacer()

                if let message = camera.errorMessage {
                    Text(message)
                        .font(.footnote)
                        .padding(10)
                        .background(.red.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                } else if !camera.isRecording {
                    Text("Celular na horizontal, no tripé, de lado para você. Corpo inteiro no quadro.")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                }

                if camera.isRecording {
                    Text(Duration.seconds(camera.elapsed).formatted(.time(pattern: .minuteSecond)))
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(.red, in: Capsule())
                }

                Button {
                    if camera.isRecording { camera.stopRecording() } else { camera.startRecording() }
                } label: {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                        if camera.isRecording {
                            RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 30, height: 30)
                        } else {
                            Circle().fill(.red).frame(width: 62, height: 62)
                        }
                    }
                }
                .disabled(camera.activeFPS == 0)
            }
            .foregroundStyle(.white)
            .padding()
        }
        .onAppear {
            camera.onFinished = { url in
                camera.stopSession()
                onVideo(url)
                dismiss()
            }
            camera.start(targetFPS: recordFPS)
        }
        .onDisappear { camera.stopSession() }
    }
}

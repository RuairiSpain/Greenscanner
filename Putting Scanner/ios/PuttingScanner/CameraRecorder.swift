import AVFoundation
import SwiftUI

/// Records a short high-frame-rate clip with the back camera.
@MainActor
final class CameraRecorder: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate {
    enum State: Equatable { case idle, preparing, ready, recording, failed(String) }

    @Published var state: State = .idle
    @Published var activeFPS: Double = 0
    @Published var finishedURL: URL?

    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var configured = false

    func prepare() async {
        guard state != .preparing, state != .recording else { return }
        state = .preparing
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard granted else {
            state = .failed("Camera access is off. Enable it in Settings > Putting Scanner.")
            return
        }
        guard !configured else { session.startRunning(); state = .ready; return }
        do {
            try configure()
            configured = true
            let session = self.session
            await Task.detached { session.startRunning() }.value
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stopSession() {
        let session = self.session
        Task.detached { if session.isRunning { session.stopRunning() } }
        if state == .ready { state = .idle }
    }

    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .inputPriority
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw NSError(domain: "PuttingScanner", code: 1, userInfo: [NSLocalizedDescriptionKey: "No back camera available."])
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input), session.canAddOutput(movieOutput) else {
            throw NSError(domain: "PuttingScanner", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot start the camera."])
        }
        session.addInput(input)
        session.addOutput(movieOutput)
        try selectFastestFormat(device)
    }

    /// Chooses the highest frame rate at 1080p or similar (240 > 120 > 60 > 30).
    private func selectFastestFormat(_ device: AVCaptureDevice) throws {
        var best: (format: AVCaptureDevice.Format, fps: Double, width: Int32)?
        for format in device.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard dims.width >= 1280, dims.width <= 1920 else { continue }
            let fps = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
            if best == nil || fps > best!.fps || (fps == best!.fps && dims.width > best!.width) {
                best = (format, fps, dims.width)
            }
        }
        guard let best else { return }
        try device.lockForConfiguration()
        device.activeFormat = best.format
        let duration = CMTime(value: 1, timescale: CMTimeScale(best.fps.rounded()))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        // A fixed focus keeps the scale stable; short exposures freeze the putter head.
        if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
        device.unlockForConfiguration()
        activeFPS = best.fps.rounded()
    }

    func startRecording() {
        guard state == .ready, !movieOutput.isRecording else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stroke-\(UUID().uuidString).mov")
        finishedURL = nil
        movieOutput.startRecording(to: url, recordingDelegate: self)
        state = .recording
    }

    func stopRecording() {
        if movieOutput.isRecording { movieOutput.stopRecording() }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        let failed = error != nil && (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true
        Task { @MainActor in
            if failed {
                self.state = .failed(error?.localizedDescription ?? "Recording failed.")
            } else {
                self.finishedURL = outputFileURL
                self.state = .ready
            }
        }
    }
}

/// Live camera preview.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

import AVFoundation
import SwiftUI

/// What Claude wants to know from the camera, while the camera screen is open.
struct CameraRequest: Identifiable {
    let id = UUID()
    let question: String
}

/// Full-screen camera with one big button. The person holds the thing up and touches the button.
struct CameraView: View {
    let onPhoto: (Data?) -> Void
    @State private var camera = Camera()

    var body: some View {
        ZStack(alignment: .bottom) {
            CameraPreview(session: camera.session).ignoresSafeArea()
            VStack(spacing: 16) {
                Button {
                    Task { onPhoto(await camera.takePhoto()) }
                } label: {
                    Text("Take photo")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .background(Theme.accent, in: .rect(cornerRadius: 28))
                }
                .accessibilityLabel("Take the photo")
                Button("Back") { onPhoto(nil) }
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .accessibilityLabel("Close the camera")
            }
            .padding(24)
        }
        .task { await camera.start() }
        .onDisappear { camera.stop() }
    }
}

@MainActor
@Observable
final class Camera: NSObject, AVCapturePhotoCaptureDelegate {
    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCapturePhotoOutput()
    @ObservationIgnored private var waiting: CheckedContinuation<Data?, Never>?

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video),
              let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        session.sessionPreset = .photo
        if session.canAddInput(input) { session.addInput(input) }
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        let session = session
        await Task.detached { session.startRunning() }.value
    }

    func stop() {
        let session = session
        Task.detached { session.stopRunning() }
    }

    func takePhoto() async -> Data? {
        guard session.isRunning else { return nil }
        return await withCheckedContinuation { continuation in
            waiting = continuation
            output.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
        }
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        Task { @MainActor in
            // Text on a box stays readable at 1600 pixels, and the upload stays small.
            waiting?.resume(returning: data.flatMap { UIImage(data: $0)?.resized(maxSide: 1600).jpegData(compressionQuality: 0.7) })
            waiting = nil
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

private extension UIImage {
    func resized(maxSide: CGFloat) -> UIImage {
        let scale = min(1, maxSide / max(size.width, size.height))
        guard scale < 1 else { return self }
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        return UIGraphicsImageRenderer(size: newSize).image { _ in draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}

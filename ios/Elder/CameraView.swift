import AVFoundation
import SwiftUI

/// "Show me": Ahly asks what the person wants to show, then answers each question about what the camera sees.
/// There is no shutter button: a photo is taken the moment the person finishes asking.
/// The chat keeps running through it, so "Done" goes back to the same conversation.
struct CameraScreen: View {
    let conversation: Conversation
    let onDone: () -> Void
    @State private var camera = Camera()
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 26

    static let question = "What would you like to show me?"
    static let event = "[opened the camera]"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.question)
                .font(.system(size: titleSize, weight: .heavy, design: .rounded))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            CameraPreview(session: camera.session)
                .clipShape(.rect(cornerRadius: 28))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Camera view")
            Tile(label: "Done", icon: "checkmark", fill: Theme.terracotta, textColor: .white,
                 iconCircle: .white.opacity(0.22), iconColor: .white, wide: true) {
                conversation.replySource = { Backend.streamReply(messages: $0) }
                onDone()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.melon.ignoresSafeArea())
        .task { await camera.start() }
        .onAppear {
            let camera = camera
            conversation.replySource = { messages in Self.answer(messages, camera: camera) }
            conversation.restart(opening: Self.question, event: Self.event)
        }
        .onDisappear {
            camera.stop()
            conversation.replySource = { Backend.streamReply(messages: $0) }
        }
    }

    /// Takes a photo now and asks Claude about it, with what was said since the camera opened.
    private static func answer(_ messages: [ChatMessage], camera: Camera) -> AsyncThrowingStream<Backend.ReplyEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    guard let jpeg = await camera.takePhoto() else {
                        continuation.yield(.text("I can't see through the camera right now."))
                        continuation.finish()
                        return
                    }
                    let opened = messages.lastIndex { $0.content == event } ?? messages.startIndex
                    let earlier = Array(messages[messages.index(after: opened)..<messages.index(before: messages.endIndex)])
                    let answer = try await Backend.see(question: messages.last?.content ?? "", jpeg: jpeg, history: earlier)
                    continuation.yield(.text(answer))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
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
        guard session.isRunning, waiting == nil else { return nil }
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
        view.backgroundColor = .black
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

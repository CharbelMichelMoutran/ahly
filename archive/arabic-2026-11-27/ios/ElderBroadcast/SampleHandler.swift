import CoreImage
import Network
import ReplayKit

/// Watches the whole screen while the person shares it, and sends the app one picture each time the screen
/// changes and then settles. The extension stays small: iOS ends broadcast extensions that use about 50 MB.
final class SampleHandler: RPBroadcastSampleHandler {
    private let queue = DispatchQueue(label: "com.charbelmoutran.elder.broadcast.frames")
    private let context = CIContext()
    private var connection: NWConnection?
    private var lastSample = Date.distantPast

    // Small grey thumbnails used to notice changes. A frame is sent once it has looked the same twice in a row.
    private var candidate: [UInt8]?
    private var sent: [UInt8]?
    private var stableCount = 0

    private let sampleInterval: TimeInterval = 0.4
    private let sentWidth: CGFloat = 590

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        queue.async { self.connect() }
    }

    override func broadcastFinished() {
        queue.sync { connection?.cancel() }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSample) >= sampleInterval,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastSample = now
        let image = CIImage(cvPixelBuffer: pixels)

        queue.sync {
            let print = fingerprint(of: image)
            if !Self.same(print, candidate) {
                candidate = print
                stableCount = 0
                return
            }
            stableCount += 1
            guard stableCount >= 1, !Self.same(print, sent), connection?.state == .ready,
                  let jpeg = jpeg(of: image) else { return }
            sent = print
            connection?.send(content: GuideLink.frame(jpeg), completion: .idempotent)
        }
    }

    // MARK: - Link to the app

    private func connect() {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: GuideLink.port)!, using: parameters)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                // A new connection always gets the current screen.
                self.sent = nil
                self.listenForStop(on: connection)
            case .waiting, .failed:
                // The app is not listening yet. Try again shortly.
                connection.cancel()
                self.queue.asyncAfter(deadline: .now() + 1) { self.connect() }
            default:
                break
            }
        }
        connection.start(queue: queue)
        self.connection = connection
    }

    private func listenForStop(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if data?.first == GuideLink.stopSignal {
                let done = NSError(domain: "Companion", code: 0, userInfo: [NSLocalizedDescriptionKey: "خلصت المساعدة. Help is finished."])
                self.finishBroadcastWithError(done)
            } else if !isComplete, error == nil {
                self.listenForStop(on: connection)
            }
        }
    }

    // MARK: - Pictures

    private func fingerprint(of image: CIImage) -> [UInt8] {
        let width = 24, height = 48
        let scaled = image.transformed(by: CGAffineTransform(
            scaleX: CGFloat(width) / image.extent.width, y: CGFloat(height) / image.extent.height))
        var pixels = [UInt8](repeating: 0, count: width * height)
        context.render(scaled, toBitmap: &pixels, rowBytes: width, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .L8, colorSpace: nil)
        return pixels
    }

    /// Small changes, such as the clock or a blinking cursor, do not count as a new screen.
    private static func same(_ a: [UInt8], _ b: [UInt8]?) -> Bool {
        guard let b, a.count == b.count else { return false }
        let difference = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(difference) / Double(a.count) < 1.5
    }

    private func jpeg(of image: CIImage) -> Data? {
        let scale = min(1, sentWidth / image.extent.width)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.jpegRepresentation(of: scaled, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.6])
    }
}

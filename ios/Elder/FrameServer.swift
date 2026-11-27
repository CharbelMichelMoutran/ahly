import Foundation
import Network

/// Receives screen pictures from the broadcast extension over a socket on this phone (see GuideLink).
@MainActor
final class FrameServer {
    var onFrame: ((Data) -> Void)?
    var onSharingChanged: ((Bool) -> Void)?

    private var listener: NWListener?
    private var connection: NWConnection?

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: GuideLink.port)!)
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// Ends the broadcast, then closes the socket.
    func stop() {
        if let connection {
            connection.send(content: Data([GuideLink.stopSignal]), completion: .contentProcessed { _ in connection.cancel() })
        }
        connection = nil
        listener?.cancel()
        listener = nil
    }

    private func accept(_ newConnection: NWConnection) {
        connection?.cancel()
        connection = newConnection
        newConnection.stateUpdateHandler = { [weak self, weak newConnection] state in
            MainActor.assumeIsolated {
                guard let self, let newConnection, self.connection === newConnection else { return }
                switch state {
                case .ready: self.onSharingChanged?(true)
                case .failed, .cancelled:
                    self.connection = nil
                    self.onSharingChanged?(false)
                default: break
                }
            }
        }
        newConnection.start(queue: .main)
        readFrame(from: newConnection)
    }

    private func readFrame(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, isComplete, error in
            guard let header, header.count == 4, error == nil, !isComplete else {
                connection.cancel()
                return
            }
            let length = header.reduce(0) { Int($0) << 8 | Int($1) }
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                MainActor.assumeIsolated {
                    guard let body, body.count == length, error == nil else {
                        connection.cancel()
                        return
                    }
                    self?.onFrame?(body)
                    self?.readFrame(from: connection)
                }
            }
        }
    }
}

import Foundation
import Network

/// Only listens on loopback. The lock protects observations and connections
/// shared by the Network callback queue and the test actor.
final class LoopbackHTTPProbe: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "EPUBQuickLookTests.HTTPProbe")
    private let lock = NSLock()
    private var observedPaths: [String] = []
    private var connections: [NWConnection] = []
    private let responseBody: Data

    init(responseBody: Data) throws {
        self.responseBody = responseBody
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.listener.stateUpdateHandler = nil
                    continuation.resume()
                case .failed(let error):
                    self?.listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    self?.listener.stateUpdateHandler = nil
                    continuation.resume(throwing: CancellationError())
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.lock.lock()
                self.connections.append(connection)
                self.lock.unlock()
                connection.start(queue: self.queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
                    guard let self, let data, !data.isEmpty else { connection.cancel(); return }
                    let path = String(decoding: data, as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "unknown"
                    self.lock.lock()
                    self.observedPaths.append(path)
                    self.lock.unlock()
                    var response = Data("HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: \(self.responseBody.count)\r\nConnection: close\r\n\r\n".utf8)
                    response.append(self.responseBody)
                    connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
            listener.start(queue: queue)
        }
    }

    func url(_ path: String) throws -> URL {
        guard let port = listener.port, let url = URL(string: "http://127.0.0.1:\(port.rawValue)/\(path)") else {
            throw URLError(.cannotConnectToHost)
        }
        return url
    }

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return observedPaths
    }

    func reset() {
        lock.lock()
        observedPaths.removeAll()
        lock.unlock()
    }

    func stop() {
        listener.cancel()
        lock.lock()
        let active = connections
        connections.removeAll()
        lock.unlock()
        active.forEach { $0.cancel() }
    }

    deinit { stop() }
}

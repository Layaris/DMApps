import Foundation
import ScreenLingoCore
import Network

/// Shows the translations in the browser of another device on the same Wi-Fi.
actor LocalServer {
    private let code: String
    private var listener: NWListener?
    private var followers: [ObjectIdentifier: NWConnection] = [:]
    private var lines: [LocalFeed.Line] = []
    private var heartbeat: Task<Void, Never>?

    init() {
        // Easy to type on another device: no letters that look like digits.
        let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        code = String((0..<6).map { _ in letters.randomElement()! })
    }

    /// Starts listening and returns the address to open.
    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // The same port each time, so a page left open finds the server again.
        let listener = try (try? NWListener(using: parameters, on: 8787)) ?? NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { continuation.yield($0) }
        }
        listener.start(queue: .global(qos: .userInitiated))
        for await state in states {
            switch state {
            case .ready:
                beat()
                guard let address = Self.wifiAddress(), let port = listener.port,
                      let url = URL(string: "http://\(address):\(port.rawValue)/?c=\(code)") else {
                    throw URLError(.notConnectedToInternet)
                }
                return url
            case .failed(let error): throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
        throw CancellationError()
    }

    func stop() {
        heartbeat?.cancel()
        listener?.cancel()
        listener = nil
        followers.values.forEach { $0.cancel() }
        followers = [:]
    }

    func show(_ lines: [LocalFeed.Line]) {
        guard lines != self.lines else { return }
        self.lines = lines
        broadcast(LocalFeed.event(lines))
    }

    private func beat() {
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await self?.broadcast(LocalFeed.heartbeat)
            }
        }
    }

    private func broadcast(_ data: Data) {
        for (id, connection) in followers {
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil { Task { await self?.drop(id) } }
            })
        }
    }

    private func drop(_ id: ObjectIdentifier) {
        followers.removeValue(forKey: id)?.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        receive(from: connection, soFar: Data())
    }

    private nonisolated func receive(from connection: NWConnection, soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let request = soFar + (data ?? Data())
            if let route = LocalFeed.route(request, code: self.code) {
                Task { await self.answer(route, on: connection) }
            } else if isComplete || error != nil || request.count > 16_384 {
                connection.cancel()
            } else {
                self.receive(from: connection, soFar: request)
            }
        }
    }

    private func answer(_ route: LocalFeed.Route, on connection: NWConnection) {
        var response = LocalFeed.response(to: route)
        guard route == .events else {
            connection.send(content: response, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            return
        }
        response += LocalFeed.event(lines)
        let id = ObjectIdentifier(connection)
        followers[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: Task { await self?.drop(id) }
            default: break
            }
        }
        connection.send(content: response, completion: .contentProcessed { _ in })
    }

    /// The address of this device on the Wi-Fi, or on its own hotspot.
    private static func wifiAddress() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return nil }
        defer { freeifaddrs(first) }
        var addresses: [String: String] = [:]
        for pointer in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let interface = pointer?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
            ) == 0 else { continue }
            addresses[String(cString: interface.ifa_name)] = host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }
        return addresses["en0"] ?? addresses["bridge100"]
    }
}

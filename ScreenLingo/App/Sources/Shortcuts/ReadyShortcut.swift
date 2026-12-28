import Foundation
<<<<<<< HEAD
import Network
import UIKit
=======
>>>>>>> claude/glossa

/// A shortcut that comes with the app. Shortcuts asks the user to confirm it and adds it whole,
/// with its automation, which iOS leaves switched off until the user turns it on.
/// `Design/shortcuts.py` describes what is in the files.
enum ReadyShortcut: String {
    case screen = "Screen"
    case panel = "Panel"
    case notifications = "Notifications"
    case screenshots = "Screenshots"

    var name: String {
        switch self {
        case .screen: String(localized: "Translate the whole screen")
        case .panel: String(localized: "Translate in a panel")
        case .notifications: String(localized: "Translate notifications")
        case .screenshots: String(localized: "Translate every screenshot")
        }
    }

    /// The files call the actions of ScreenLingo by its identifier. A tool that installs the app
    /// under another one leaves them without their actions, and only the way by hand remains.
    static let isAvailable = Bundle.main.bundleIdentifier == "app.screenlingo.ios"

<<<<<<< HEAD
    /// Hands the file over to Shortcuts, which fetches it from an address.
    func add() async throws {
        guard let file = Bundle.main.url(forResource: rawValue, withExtension: "shortcut") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let offer = try FileOffer(Data(contentsOf: file))
        let address = try await offer.start()
        // ScreenLingo is in the background while Shortcuts loads the file.
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        task = app.beginBackgroundTask {
            offer.stop()
            app.endBackgroundTask(task)
        }
        var link = URLComponents(string: "shortcuts://import-shortcut")!
        link.queryItems = [URLQueryItem(name: "url", value: address.absoluteString), URLQueryItem(name: "name", value: name)]
        await app.open(link.url!)
        try? await Task.sleep(for: .seconds(20))
        offer.stop()
        app.endBackgroundTask(task)
    }
}

/// Serves one file to the other apps on this device, for as long as it takes to open it.
private nonisolated final class FileOffer: Sendable {
    private let response: Data
    private let listener: NWListener

    init(_ file: Data) throws {
        response = Data("""
            HTTP/1.1 200 OK\r
            Content-Type: application/octet-stream\r
            Content-Length: \(file.count)\r
            Connection: close\r
            \r

            """.utf8) + file
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        listener.newConnectionHandler = { [response] connection in
            connection.start(queue: .global(qos: .userInitiated))
            // What is asked does not matter: there is only one file.
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
                connection.send(content: response, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { continuation.yield($0) }
        }
        listener.start(queue: .global(qos: .userInitiated))
        for await state in states {
            switch state {
            case .ready:
                guard let port = listener.port, let address = URL(string: "http://127.0.0.1:\(port.rawValue)/ScreenLingo.shortcut")
                else { throw URLError(.badURL) }
                return address
            case .failed(let error): throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
        throw CancellationError()
    }

    func stop() { listener.cancel() }
}
=======
    /// A copy named in the language of the app, since the shortcut takes the name of its file.
    func file() throws -> URL {
        guard let original = Bundle.main.url(forResource: rawValue, withExtension: "shortcut") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let copy = URL.temporaryDirectory.appending(path: name).appendingPathExtension("shortcut")
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: original, to: copy)
        return copy
    }
}
>>>>>>> claude/glossa

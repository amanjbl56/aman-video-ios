import Foundation
import Network

// Kleine lokale HTTP-server die het gekozen videobestand aan de tv serveert.
// Ondersteunt Range-requests (206) en de DLNA-headers die Samsung verwacht,
// zodat de tv kan bufferen, pauzeren en spoelen.

final class LocalMediaServer {
    private let queue = DispatchQueue(label: "aman.video.mediaserver")
    private var listener: NWListener?
    private var fileURL: URL?
    private var contentType: String = "video/mp4"

    private(set) var port: UInt16 = 0
    var isRunning: Bool { listener != nil }

    /// Start de server voor één bestand; geeft de gekozen poort terug.
    func start(fileURL: URL, contentType: String) async throws -> UInt16 {
        stop()
        self.fileURL = fileURL
        self.contentType = contentType

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let newListener = try NWListener(using: parameters)
        listener = newListener

        newListener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let box = ResumeBox()
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let assignedPort = newListener.port?.rawValue ?? 0
                    self?.port = assignedPort
                    box.resume {
                        if assignedPort > 0 {
                            continuation.resume(returning: assignedPort)
                        } else {
                            continuation.resume(throwing: ServerError.noPort)
                        }
                    }
                case .failed(let error):
                    box.resume {
                        continuation.resume(throwing: error)
                    }
                case .cancelled:
                    box.resume {
                        continuation.resume(throwing: ServerError.cancelled)
                    }
                default:
                    break
                }
            }
            newListener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    enum ServerError: Error {
        case noPort
        case cancelled
    }

    private final class ResumeBox {
        private var resumed = false
        private let lock = NSLock()
        func resume(_ action: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !resumed else { return }
            resumed = true
            action()
        }
    }

    // MARK: - Verbinding afhandelen

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(connection: connection, buffer: Data())
    }

    private func receiveRequest(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data = data {
                accumulated.append(data)
            }
            let headerEnd = accumulated.range(of: Data("\r\n\r\n".utf8))
            if headerEnd == nil, !isComplete, error == nil, accumulated.count < 65536 {
                self.receiveRequest(connection: connection, buffer: accumulated)
                return
            }
            guard let headerText = String(data: accumulated, encoding: .utf8) else {
                connection.cancel()
                return
            }
            self.respond(to: headerText, connection: connection)
        }
    }

    private func respond(to headerText: String, connection: NWConnection) {
        let lines = headerText.components(separatedBy: "\r\n")
        let requestParts = (lines.first ?? "").split(separator: " ")
        let method = requestParts.first.map(String.init)?.uppercased() ?? "GET"

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        guard let fileURL = fileURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
              let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize > 0 else {
            sendSimple(connection: connection, status: "404 Not Found")
            return
        }

        // Range-request parsen: "bytes=start-end", "bytes=start-", "bytes=-suffix"
        var start: Int64 = 0
        var end: Int64 = fileSize - 1
        var isPartial = false
        if let range = headers["range"], range.lowercased().hasPrefix("bytes=") {
            let spec = String(range.dropFirst("bytes=".count))
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
            if bounds.count == 2 {
                if bounds[0].isEmpty, let suffix = Int64(bounds[1]), suffix > 0 {
                    start = max(fileSize - suffix, 0)
                    isPartial = true
                } else if let parsedStart = Int64(bounds[0]) {
                    start = min(max(parsedStart, 0), fileSize - 1)
                    if let parsedEnd = Int64(bounds[1]) {
                        end = min(max(parsedEnd, start), fileSize - 1)
                    }
                    isPartial = true
                }
            }
        }

        let length = end - start + 1
        var response = isPartial
            ? "HTTP/1.1 206 Partial Content\r\n"
            : "HTTP/1.1 200 OK\r\n"
        response += "Content-Type: \(contentType)\r\n"
        response += "Content-Length: \(length)\r\n"
        response += "Accept-Ranges: bytes\r\n"
        if isPartial {
            response += "Content-Range: bytes \(start)-\(end)/\(fileSize)\r\n"
        }
        // DLNA-headers die Samsung (en andere tv's) verwachten.
        response += "transferMode.dlna.org: Streaming\r\n"
        response += "contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n"
        response += "Server: AmanVideo/1.0 DLNADOC/1.50 UPnP/1.0\r\n"
        response += "Connection: close\r\n"
        response += "\r\n"

        let headerData = Data(response.utf8)
        if method == "HEAD" {
            connection.send(content: headerData, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            sendSimple(connection: connection, status: "500 Internal Server Error")
            return
        }
        try? handle.seek(toOffset: UInt64(start))

        connection.send(content: headerData, isComplete: false, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.streamBody(connection: connection, handle: handle, remaining: length)
        })
    }

    private func streamBody(connection: NWConnection, handle: FileHandle, remaining: Int64) {
        guard remaining > 0 else {
            try? handle.close()
            connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
            return
        }
        let chunkSize = Int(min(Int64(262144), remaining))
        let data: Data
        do {
            data = try handle.read(upToCount: chunkSize) ?? Data()
        } catch {
            try? handle.close()
            connection.cancel()
            return
        }
        guard !data.isEmpty else {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: data, isComplete: false, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.streamBody(connection: connection, handle: handle,
                             remaining: remaining - Int64(data.count))
        })
    }

    private func sendSimple(connection: NWConnection, status: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(response.utf8), isComplete: true, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

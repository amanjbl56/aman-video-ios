import SwiftUI
import Combine
import Network
import UIKit
import Darwin

// Wi-Fi Transfer (v2): lokale HTTP-server op de iPhone waarmee je via de
// browser van een computer of andere telefoon video's naar de bibliotheek
// uploadt — zoals "Enable Wi-Fi Transfer" in OutPlayer.
//
// Aanpak (bewust géén multipart/form-data): de uploadpagina stuurt elk
// bestand apart als raw POST-body naar /upload, met de bestandsnaam in de
// X-Filename-header en een Content-Length. Multipart zou boundary-parsing
// over chunk-grenzen heen vereisen (foutgevoelig bij grote bestanden);
// raw per bestand is simpel, streamt 1-op-1 naar schijf en geeft via
// XMLHttpRequest exacte voortgang per bestand. De server houdt nooit een
// heel bestand in het geheugen: ontvangen chunks gaan direct naar een
// tijdelijk bestand, dat daarna via LibraryStore.importStagedFiles wordt
// geïmporteerd (in de huidige map als folderID is meegegeven).

// MARK: - View (contract: Library presenteert dit als sheet)

struct WiFiTransferView: View {
    @StateObject private var controller: WiFiTransferController
    @Environment(\.dismiss) private var dismiss
    @State private var didAutoStart = false
    @State private var copiedAddress = false

    init(store: LibraryStore, folderID: UUID?) {
        _controller = StateObject(
            wrappedValue: WiFiTransferController(store: store, folderID: folderID)
        )
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: Binding(
                        get: { controller.isEnabled },
                        set: { controller.setEnabled($0) }
                    )) {
                        Label("Wi-Fi Transfer", systemImage: "wifi")
                    }
                    if controller.isEnabled {
                        serverStatusRow
                    } else {
                        Text("De server staat uit. Zet Wi-Fi Transfer aan om video's via je browser te uploaden.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(controller.folderID == nil
                         ? "Ontvangen video's komen in je bibliotheek."
                         : "Ontvangen video's komen in de huidige map.")
                }

                Section {
                    stepRow(number: 1, text: "Zorg dat je iPhone en je computer of andere telefoon op hetzelfde wifi-netwerk zitten.")
                    stepRow(number: 2, text: "Open het adres hierboven in de browser op je computer of telefoon.")
                    stepRow(number: 3, text: "Kies één of meer video's en tik op Uploaden. Je ziet de voortgang per bestand.")
                    stepRow(number: 4, text: "Houd Aman Video open tot alles klaar is; de video's verschijnen daarna in je bibliotheek.")
                } header: {
                    Text("Zo werkt het")
                } footer: {
                    Text("Ondersteund: MP4, MOV, M4V en 3GP (ook 4K en HDR als je iPhone dat kan). MKV, AVI en WebM kan iOS niet afspelen en worden geweigerd; zet die eerst om naar MP4. Iedereen op hetzelfde wifi-netwerk kan uploaden zolang de server aanstaat, dus zet hem daarna weer uit.")
                }

                if !controller.transfers.isEmpty {
                    Section("Ontvangen") {
                        ForEach(controller.transfers) { transfer in
                            transferRow(transfer)
                        }
                    }
                }

                if let errorText = controller.errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Button("Opnieuw proberen") {
                            controller.restart()
                        }
                    }
                }
            }
            .navigationTitle("Wi-Fi Transfer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                }
            }
            .onAppear {
                if !didAutoStart {
                    didAutoStart = true
                    controller.start()
                }
            }
            .onDisappear {
                controller.stop()
            }
        }
    }

    @ViewBuilder
    private var serverStatusRow: some View {
        if let address = controller.address {
            VStack(alignment: .leading, spacing: 8) {
                Text("Open dit adres in je browser:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(address)
                    .font(.system(.title3, design: .monospaced, weight: .semibold))
                    .textSelection(.enabled)
                Button {
                    UIPasteboard.general.string = address
                    copiedAddress = true
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        copiedAddress = false
                    }
                } label: {
                    Label(copiedAddress ? "Gekopieerd" : "Kopieer adres",
                          systemImage: copiedAddress ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 4)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text(controller.statusText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func stepRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.blue.gradient, in: Circle())
            Text(text)
                .font(.subheadline)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func transferRow(_ transfer: WiFiTransferItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: transfer.state.iconName)
                    .foregroundStyle(transfer.state.color)
                Text(transfer.name)
                    .lineLimit(1)
                Spacer()
                Text(transfer.state.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if transfer.state == .bezig {
                ProgressView(value: Double(transfer.receivedBytes),
                             total: Double(max(transfer.totalBytes, 1)))
                Text("\(Format.fileSize(transfer.receivedBytes)) van \(Format.fileSize(transfer.totalBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if transfer.state == .importeren {
                ProgressView()
                Text("Controleren en toevoegen aan je bibliotheek…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if transfer.state == .klaar {
                Text(Format.fileSize(transfer.totalBytes))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if case .mislukt(let message) = transfer.state {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Eén upload in de app-lijst

struct WiFiTransferItem: Identifiable {
    enum State: Equatable {
        case bezig
        case importeren
        case klaar
        case mislukt(String)

        var label: String {
            switch self {
            case .bezig: return "Bezig…"
            case .importeren: return "Importeren…"
            case .klaar: return "Klaar"
            case .mislukt: return "Mislukt"
            }
        }

        var iconName: String {
            switch self {
            case .bezig: return "arrow.down.circle"
            case .importeren: return "arrow.triangle.2.circlepath"
            case .klaar: return "checkmark.circle.fill"
            case .mislukt: return "xmark.circle.fill"
            }
        }

        var color: Color {
            switch self {
            case .bezig, .importeren: return .blue
            case .klaar: return .green
            case .mislukt: return .red
            }
        }
    }

    let id: UUID
    var name: String
    var receivedBytes: Int64
    var totalBytes: Int64
    var state: State
}

// MARK: - Controller (server aan/uit + ontvangen bestanden importeren)

@MainActor
final class WiFiTransferController: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var isRunning = false
    @Published private(set) var address: String?
    @Published private(set) var statusText = "Server starten…"
    @Published private(set) var errorText: String?
    @Published private(set) var transfers: [WiFiTransferItem] = []

    let folderID: UUID?
    private let store: LibraryStore
    private let server = WiFiUploadServer()
    private var isStarting = false
    private var generation = 0
    private var importChain: Task<Void, Never>?

    init(store: LibraryStore, folderID: UUID?) {
        self.store = store
        self.folderID = folderID

        // Server-callbacks komen van de netwerkqueue; alles hieronder
        // draait op de main actor. De handlers zijn upsert-tolerant,
        // zodat de volgorde van de losse Tasks niet uitmaakt.
        server.onUploadStarted = { [weak self] id, name, total in
            Task { @MainActor in self?.uploadStarted(id: id, name: name, total: total) }
        }
        server.onProgress = { [weak self] id, name, received, total in
            Task { @MainActor in self?.uploadProgress(id: id, name: name, received: received, total: total) }
        }
        server.onFinished = { [weak self] id, url, title in
            Task { @MainActor in self?.uploadFinished(id: id, url: url, title: title) }
        }
        server.onFailed = { [weak self] id, name, message in
            Task { @MainActor in self?.uploadFailed(id: id, name: name, message: message) }
        }
        server.onServerError = { [weak self] message in
            Task { @MainActor in self?.serverFailed(message: message) }
        }
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            start()
        } else {
            stop()
        }
    }

    func start() {
        guard !isRunning, !isStarting else { return }
        isEnabled = true
        isStarting = true
        errorText = nil
        statusText = "Server starten…"
        generation += 1
        let currentGeneration = generation

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let port = try await self.server.start(preferredPort: 8080)
                guard currentGeneration == self.generation else { return }
                self.isStarting = false
                self.isRunning = true
                UIApplication.shared.isIdleTimerDisabled = true
                if let ip = WiFiTransferSupport.localWiFiIPAddress() {
                    self.address = "http://\(ip):\(port)"
                    self.statusText = "Server draait."
                } else {
                    self.address = nil
                    self.statusText = "Server draait op poort \(port), maar er is geen wifi-adres gevonden."
                    self.errorText = "Geen wifi-adres gevonden. Verbind je iPhone met wifi (niet alleen mobiel internet) en probeer het opnieuw."
                }
            } catch {
                guard currentGeneration == self.generation else { return }
                self.isStarting = false
                self.isRunning = false
                self.isEnabled = false
                self.address = nil
                UIApplication.shared.isIdleTimerDisabled = false
                self.errorText = "De Wi-Fi Transfer-server kon niet starten. Controleer of wifi aanstaat en probeer het opnieuw."
            }
        }
    }

    func stop() {
        generation += 1
        isEnabled = false
        isStarting = false
        isRunning = false
        address = nil
        statusText = "Server staat uit."
        UIApplication.shared.isIdleTimerDisabled = false
        server.stop()
        // Lopende uploads zijn afgebroken door het stoppen van de server.
        for index in transfers.indices where transfers[index].state == .bezig {
            transfers[index].state = .mislukt("Server gestopt; de upload is afgebroken.")
        }
    }

    func restart() {
        stop()
        start()
    }

    private func serverFailed(message: String) {
        guard isRunning else { return }
        isRunning = false
        isEnabled = false
        address = nil
        UIApplication.shared.isIdleTimerDisabled = false
        errorText = message
    }

    // MARK: - Server-events

    private func uploadStarted(id: UUID, name: String, total: Int64) {
        guard !transfers.contains(where: { $0.id == id }) else { return }
        transfers.insert(
            WiFiTransferItem(id: id, name: name, receivedBytes: 0,
                             totalBytes: total, state: .bezig),
            at: 0
        )
    }

    private func uploadProgress(id: UUID, name: String, received: Int64, total: Int64) {
        if let index = transfers.firstIndex(where: { $0.id == id }) {
            guard transfers[index].state == .bezig else { return }
            transfers[index].receivedBytes = received
            transfers[index].totalBytes = total
        } else {
            transfers.insert(
                WiFiTransferItem(id: id, name: name, receivedBytes: received,
                                 totalBytes: total, state: .bezig),
                at: 0
            )
        }
    }

    private func uploadFailed(id: UUID, name: String, message: String) {
        if let index = transfers.firstIndex(where: { $0.id == id }) {
            // Een al geïmporteerd bestand niet alsnog als mislukt markeren.
            guard transfers[index].state == .bezig else { return }
            transfers[index].state = .mislukt(message)
        } else {
            transfers.insert(
                WiFiTransferItem(id: id, name: name, receivedBytes: 0,
                                 totalBytes: 0, state: .mislukt(message)),
                at: 0
            )
        }
    }

    private func uploadFinished(id: UUID, url: URL, title: String) {
        if let index = transfers.firstIndex(where: { $0.id == id }) {
            transfers[index].receivedBytes = transfers[index].totalBytes
            transfers[index].state = .importeren
        } else {
            transfers.insert(
                WiFiTransferItem(id: id, name: title, receivedBytes: 0,
                                 totalBytes: 0, state: .importeren),
                at: 0
            )
        }
        enqueueImport(id: id, url: url, title: title)
    }

    /// Importeer ontvangen bestanden één voor één (nooit parallel), ook als
    /// de sheet intussen gesloten wordt: store en folderID worden sterk
    /// vastgehouden, alleen de UI-update is zwak.
    private func enqueueImport(id: UUID, url: URL, title: String) {
        let previous = importChain
        let store = self.store
        let folderID = self.folderID
        importChain = Task { @MainActor [weak self] in
            await previous?.value
            store.errorMessage = nil
            await store.importStagedFiles([(url: url, title: title)], folderID: folderID)
            if let message = store.errorMessage {
                self?.markTransfer(id: id, state: .mislukt(message))
            } else {
                self?.markTransfer(id: id, state: .klaar)
            }
        }
    }

    private func markTransfer(id: UUID, state: WiFiTransferItem.State) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        transfers[index].state = state
    }
}

// MARK: - HTTP-server (NWListener, zelfde patroon als LocalMediaServer)

enum WiFiServerError: Error {
    case cancelled
    case noPort
}

final class WiFiUploadServer {
    var onUploadStarted: ((UUID, String, Int64) -> Void)?
    var onProgress: ((UUID, String, Int64, Int64) -> Void)?
    var onFinished: ((UUID, URL, String) -> Void)?
    var onFailed: ((UUID, String, String) -> Void)?
    var onServerError: ((String) -> Void)?

    private let queue = DispatchQueue(label: "aman.video.wifitransfer")
    private let lock = NSLock()
    private var listener: NWListener?
    private var handlers: [UUID: WiFiConnectionHandler] = [:]

    /// Start op de voorkeurspoort (8080); is die bezet, dan een vrije poort.
    func start(preferredPort: UInt16) async throws -> UInt16 {
        stop()
        do {
            return try await startListener(port: preferredPort)
        } catch WiFiServerError.cancelled {
            throw WiFiServerError.cancelled
        } catch {
            return try await startListener(port: nil)
        }
    }

    func stop() {
        lock.lock()
        let oldListener = listener
        listener = nil
        let oldHandlers = Array(handlers.values)
        handlers.removeAll()
        lock.unlock()

        oldListener?.cancel()
        for handler in oldHandlers {
            handler.cancelFromServer()
        }
    }

    private func startListener(port: UInt16?) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let newListener: NWListener
        if let port = port, let endpointPort = NWEndpoint.Port(rawValue: port) {
            newListener = try NWListener(using: parameters, on: endpointPort)
        } else {
            newListener = try NWListener(using: parameters)
        }

        lock.lock()
        let oldListener = listener
        listener = newListener
        lock.unlock()
        oldListener?.cancel()

        newListener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let box = WiFiResumeOnce()
            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let assignedPort = newListener.port?.rawValue ?? 0
                    box.resume {
                        if assignedPort > 0 {
                            continuation.resume(returning: assignedPort)
                        } else {
                            continuation.resume(throwing: WiFiServerError.noPort)
                        }
                    }
                case .failed:
                    let resumed = box.resume {
                        continuation.resume(throwing: WiFiServerError.noPort)
                    }
                    if !resumed {
                        // Server viel weg ná een geslaagde start (bv. wifi uit).
                        self?.onServerError?("De Wi-Fi Transfer-server is gestopt. Controleer je wifi-verbinding en zet de server opnieuw aan.")
                    }
                case .cancelled:
                    box.resume {
                        continuation.resume(throwing: WiFiServerError.cancelled)
                    }
                default:
                    break
                }
            }
            newListener.start(queue: queue)
        }
    }

    private func accept(_ connection: NWConnection) {
        let handler = WiFiConnectionHandler(
            connection: connection,
            queue: queue,
            onUploadStarted: { [weak self] id, name, total in
                self?.onUploadStarted?(id, name, total)
            },
            onProgress: { [weak self] id, name, received, total in
                self?.onProgress?(id, name, received, total)
            },
            onFinished: { [weak self] id, url, title in
                self?.onFinished?(id, url, title)
            },
            onFailed: { [weak self] id, name, message in
                self?.onFailed?(id, name, message)
            },
            onClose: { [weak self] id in
                guard let self = self else { return }
                self.lock.lock()
                self.handlers[id] = nil
                self.lock.unlock()
            }
        )
        lock.lock()
        handlers[handler.id] = handler
        lock.unlock()
        handler.start()
    }
}

/// Voorkomt dat een continuation twee keer wordt hervat.
private final class WiFiResumeOnce {
    private var resumed = false
    private let lock = NSLock()

    @discardableResult
    func resume(_ action: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return false }
        resumed = true
        action()
        return true
    }
}

// MARK: - Eén verbinding: pagina serveren of één bestand streamend ontvangen
//
// Alle toestand van de handler wordt alleen op de serverqueue aangeraakt
// (receive-callbacks + timeout + cancelFromServer via queue.async).

private final class WiFiConnectionHandler {
    let id = UUID()

    private let connection: NWConnection
    private let queue: DispatchQueue
    private let onUploadStarted: (UUID, String, Int64) -> Void
    private let onProgress: (UUID, String, Int64, Int64) -> Void
    private let onFinished: (UUID, URL, String) -> Void
    private let onFailed: (UUID, String, String) -> Void
    private let onClose: (UUID) -> Void

    private var headerBuffer = Data()
    private var headerParsed = false
    private var contentLength: Int64 = 0
    private var receivedBytes: Int64 = 0
    private var lastReportedBytes: Int64 = 0
    private var fileName = ""
    private var fileHandle: FileHandle?
    private var tempURL: URL?
    /// Als gezet: body wel uitlezen (zodat de browser ons antwoord echt
    /// ontvangt in plaats van een reset), maar niets bewaren.
    private var discardResponse: (status: String, message: String)?
    private var uploadAnnounced = false
    private var failureNotified = false
    private var finished = false
    private var closed = false
    private var timeoutItem: DispatchWorkItem?

    init(connection: NWConnection,
         queue: DispatchQueue,
         onUploadStarted: @escaping (UUID, String, Int64) -> Void,
         onProgress: @escaping (UUID, String, Int64, Int64) -> Void,
         onFinished: @escaping (UUID, URL, String) -> Void,
         onFailed: @escaping (UUID, String, String) -> Void,
         onClose: @escaping (UUID) -> Void) {
        self.connection = connection
        self.queue = queue
        self.onUploadStarted = onUploadStarted
        self.onProgress = onProgress
        self.onFinished = onFinished
        self.onFailed = onFailed
        self.onClose = onClose
    }

    func start() {
        connection.start(queue: queue)
        scheduleTimeout()
        receive()
    }

    func cancelFromServer() {
        queue.async { [weak self] in
            self?.fail(message: "Server gestopt; de upload is afgebroken.")
        }
    }

    // MARK: Ontvangen

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262144) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.finished else { return }
            if error != nil {
                self.fail(message: "De verbinding is verbroken. Controleer je wifi en probeer het opnieuw.")
                return
            }
            if let data = data, !data.isEmpty {
                self.scheduleTimeout()
                self.process(data)
                if self.finished { return }
            }
            if isComplete {
                if self.headerParsed, self.receivedBytes < self.contentLength {
                    self.fail(message: "De verbinding is verbroken voordat het bestand helemaal binnen was.")
                } else if !self.headerParsed {
                    self.teardown()
                }
                return
            }
            self.receive()
        }
    }

    private func process(_ data: Data) {
        guard !headerParsed else {
            processBody(data)
            return
        }
        headerBuffer.append(data)
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = headerBuffer.range(of: separator) else {
            if headerBuffer.count > 65536 {
                sendJSON(status: "431 Request Header Fields Too Large",
                         message: "Verzoek te groot.")
                finished = true
            }
            return
        }
        let headerData = headerBuffer.subdata(in: 0..<headerEnd.lowerBound)
        let bodyStart = headerBuffer.subdata(in: headerEnd.upperBound..<headerBuffer.count)
        headerBuffer = Data()
        headerParsed = true

        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendJSON(status: "400 Bad Request", message: "Ongeldig verzoek.")
            finished = true
            return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        let requestParts = (lines.first ?? "").split(separator: " ")
        let method = requestParts.first.map(String.init)?.uppercased() ?? "GET"
        let path = requestParts.count > 1 ? String(requestParts[1]) : "/"
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
            headers[key] = parts[1].trimmingCharacters(in: .whitespaces)
        }

        switch (method, path) {
        case ("GET", "/"), ("GET", "/index.html"):
            sendResponse(status: "200 OK",
                         contentType: "text/html; charset=utf-8",
                         body: Data(WiFiTransferSupport.uploadPageHTML.utf8))
            finished = true
        case ("HEAD", "/"), ("HEAD", "/index.html"):
            sendResponse(status: "200 OK",
                         contentType: "text/html; charset=utf-8",
                         body: Data(),
                         declaredLength: WiFiTransferSupport.uploadPageHTML.utf8.count)
            finished = true
        case ("GET", "/favicon.ico"):
            sendResponse(status: "204 No Content", contentType: "text/plain", body: Data())
            finished = true
        case ("POST", "/upload"):
            setupUpload(headers: headers)
            if finished { return }
            if contentLength == 0 {
                completeUpload()
            } else if !bodyStart.isEmpty {
                processBody(bodyStart)
            }
        default:
            sendJSON(status: "404 Not Found",
                     message: "Deze pagina bestaat niet. Open het adres uit de app opnieuw.")
            finished = true
        }
    }

    // MARK: Upload opzetten + valideren

    private func setupUpload(headers: [String: String]) {
        if let expect = headers["expect"], expect.lowercased().contains("100-continue") {
            connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8),
                            isComplete: false, completion: .idempotent)
        }

        guard let lengthText = headers["content-length"],
              let length = Int64(lengthText), length >= 0 else {
            // Zonder Content-Length kunnen we niet streamen (chunked wordt
            // niet ondersteund); de uploadpagina stuurt altijd een lengte.
            sendJSON(status: "411 Length Required",
                     message: "Upload zonder bestandsgrootte wordt niet ondersteund. Gebruik de uploadpagina uit de app.")
            finished = true
            return
        }
        contentLength = length

        let rawName = headers["x-filename"] ?? ""
        let decodedName = rawName.removingPercentEncoding ?? rawName
        fileName = WiFiTransferSupport.sanitizedFileName(decodedName)

        // Vanaf hier verschijnt de upload ook in de app-lijst, ook als hij
        // wordt geweigerd.
        uploadAnnounced = true
        onUploadStarted(id, fileName.isEmpty ? "Onbekend bestand" : fileName, contentLength)

        let ext = (fileName as NSString).pathExtension.lowercased()
        if fileName.isEmpty {
            reject(status: "400 Bad Request",
                   message: "Bestandsnaam ontbreekt. Kies het bestand opnieuw op de uploadpagina.")
            return
        }
        if length == 0 {
            reject(status: "400 Bad Request",
                   message: "\"\(fileName)\" is leeg en is niet toegevoegd.")
            return
        }
        guard WiFiTransferSupport.allowedExtensions.contains(ext) else {
            reject(status: "415 Unsupported Media Type",
                   message: "\"\(fileName)\" wordt niet ondersteund. Alleen MP4, MOV, M4V en 3GP kunnen worden toegevoegd; zet MKV, AVI of WebM eerst om naar MP4.")
            return
        }
        if let available = WiFiTransferSupport.availableDiskBytes(), length > available {
            reject(status: "507 Insufficient Storage",
                   message: "Niet genoeg vrije ruimte op je iPhone voor \"\(fileName)\" (\(Format.fileSize(length))). Maak ruimte vrij en probeer het opnieuw.")
            return
        }

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("wifi-\(UUID().uuidString).\(ext)")
        guard FileManager.default.createFile(atPath: staging.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: staging) else {
            reject(status: "500 Internal Server Error",
                   message: "Het bestand kon niet worden bewaard op je iPhone. Probeer het opnieuw.")
            return
        }
        tempURL = staging
        fileHandle = handle
    }

    /// Weiger de upload, maar lees de body nog wel uit (discard) zodat de
    /// browser ons Nederlandse antwoord betrouwbaar ontvangt. De app-lijst
    /// toont de afwijzing meteen.
    private func reject(status: String, message: String) {
        discardResponse = (status: status, message: message)
        if !failureNotified {
            failureNotified = true
            onFailed(id, fileName.isEmpty ? "Onbekend bestand" : fileName, message)
        }
    }

    // MARK: Body streamen naar schijf

    private func processBody(_ data: Data) {
        guard !finished else { return }
        let remaining = contentLength - receivedBytes
        guard remaining > 0 else { return }
        let take = Int(min(Int64(data.count), remaining))
        let chunk = take == data.count ? data : data.prefix(take)
        receivedBytes += Int64(take)

        if discardResponse == nil, let handle = fileHandle {
            do {
                try handle.write(contentsOf: chunk)
            } catch {
                // Bijvoorbeeld schijf vol tijdens het schrijven: tijdelijk
                // bestand weggooien en de rest uitlezen voor het antwoord.
                try? handle.close()
                fileHandle = nil
                if let tempURL = tempURL {
                    try? FileManager.default.removeItem(at: tempURL)
                    self.tempURL = nil
                }
                reject(status: "507 Insufficient Storage",
                       message: "Bewaren op je iPhone is mislukt (mogelijk is de opslag vol). Maak ruimte vrij en probeer het opnieuw.")
            }
        }

        if discardResponse == nil,
           receivedBytes == contentLength || receivedBytes - lastReportedBytes >= 1_048_576 {
            lastReportedBytes = receivedBytes
            onProgress(id, fileName, receivedBytes, contentLength)
        }

        if receivedBytes >= contentLength {
            completeUpload()
        }
    }

    private func completeUpload() {
        guard !finished else { return }
        finished = true
        if let handle = fileHandle {
            try? handle.synchronize()
            try? handle.close()
            fileHandle = nil
        }

        if let discard = discardResponse {
            if let tempURL = tempURL {
                try? FileManager.default.removeItem(at: tempURL)
                self.tempURL = nil
            }
            sendJSON(status: discard.status, message: discard.message)
            return
        }

        guard let tempURL = tempURL else {
            sendJSON(status: "500 Internal Server Error",
                     message: "Het ontvangen bestand is kwijtgeraakt. Probeer het opnieuw.")
            if !failureNotified {
                failureNotified = true
                onFailed(id, fileName, "Het ontvangen bestand is kwijtgeraakt. Probeer het opnieuw.")
            }
            return
        }
        // Eigendom van het tijdelijke bestand gaat naar de import; teardown
        // mag het niet meer verwijderen.
        self.tempURL = nil
        var title = (fileName as NSString).deletingPathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = "Video" }
        sendJSON(status: "200 OK", message: "Ontvangen: \(fileName)", ok: true)
        onFinished(id, tempURL, title)
    }

    // MARK: Afsluiten / fouten

    private func fail(message: String) {
        guard !finished else {
            teardown()
            return
        }
        finished = true
        if uploadAnnounced, !failureNotified {
            failureNotified = true
            onFailed(id, fileName.isEmpty ? "Onbekend bestand" : fileName, message)
        }
        teardown()
    }

    private func teardown() {
        guard !closed else { return }
        closed = true
        timeoutItem?.cancel()
        timeoutItem = nil
        if let handle = fileHandle {
            try? handle.close()
            fileHandle = nil
        }
        if let tempURL = tempURL {
            try? FileManager.default.removeItem(at: tempURL)
            self.tempURL = nil
        }
        connection.cancel()
        onClose(id)
    }

    private func scheduleTimeout() {
        timeoutItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.fail(message: "Upload gestopt: er kwam 3 minuten geen gegevens binnen. Controleer je wifi en probeer het opnieuw.")
        }
        timeoutItem = item
        queue.asyncAfter(deadline: .now() + 180, execute: item)
    }

    // MARK: Antwoorden

    private func sendJSON(status: String, message: String, ok: Bool = false) {
        let object: [String: Any] = ["ok": ok, "message": message]
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        sendResponse(status: status, contentType: "application/json; charset=utf-8", body: body)
    }

    private func sendResponse(status: String, contentType: String, body: Data,
                              declaredLength: Int? = nil) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(declaredLength ?? body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Server: AmanVideo/2.0\r\n"
        header += "Connection: close\r\n"
        header += "\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, isComplete: true,
                        completion: .contentProcessed { [weak self] _ in
                            self?.teardown()
                        })
    }
}

// MARK: - Hulpfuncties: formaten, bestandsnamen, wifi-IP, uploadpagina

enum WiFiTransferSupport {
    /// Zelfde formaten als de import (LibraryStore/Importers): wat iOS echt
    /// kan afspelen. De import controleert daarna nogmaals met AVFoundation.
    static let allowedExtensions: Set<String> = ["mp4", "mov", "m4v", "3gp"]

    /// Haal padcomponenten en stuurtekens uit een aangeleverde bestandsnaam,
    /// zodat een upload nooit buiten de tijdelijke map kan belanden.
    static func sanitizedFileName(_ raw: String) -> String {
        let lastComponent = raw
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .last
            .map(String.init) ?? ""
        var cleaned = ""
        cleaned.unicodeScalars.append(contentsOf: lastComponent.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        })
        var name = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") {
            name.removeFirst()
        }
        if name.count > 180 {
            let ext = (name as NSString).pathExtension
            let base = String((name as NSString).deletingPathExtension.prefix(160))
            name = ext.isEmpty ? base : base + "." + ext
        }
        return name
    }

    static func availableDiskBytes() -> Int64? {
        let directory = FileManager.default.temporaryDirectory
        let values = try? directory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// IPv4-adres van de wifi-interface (en0), via getifaddrs. Andere
    /// en*-interfaces zijn fallback; loopback, link-local en mobiel
    /// internet (pdp_ip*) tellen niet mee, want daar kan de browser van
    /// een computer niet bij.
    static func localWiFiIPAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }

        var fallback: String?
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            defer { pointer = interface.ifa_next }
            guard let address = interface.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var addr = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            guard let cString = inet_ntoa(addr.sin_addr) else { continue }
            let ip = String(cString: cString)
            if ip.hasPrefix("127.") || ip.hasPrefix("169.254.") { continue }
            if name == "en0" {
                return ip
            }
            if fallback == nil {
                fallback = ip
            }
        }
        return fallback
    }

    // MARK: Uploadpagina (Nederlands, voortgang per bestand + totaal)
    //
    // Elk bestand gaat als aparte raw POST naar /upload (zie bovenaan dit
    // bestand waarom geen multipart). XMLHttpRequest geeft uploadvoortgang;
    // fetch kan dat in browsers nog niet betrouwbaar.

    static let uploadPageHTML = """
    <!DOCTYPE html>
    <html lang="nl">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Aman Video — Wi-Fi Transfer</title>
    <style>
      :root { color-scheme: light dark; }
      * { box-sizing: border-box; }
      body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
             margin: 0; padding: 24px 16px 48px; background: #f2f2f7; color: #1c1c1e; }
      @media (prefers-color-scheme: dark) { body { background: #000; color: #f2f2f7; } }
      main { max-width: 640px; margin: 0 auto; }
      h1 { font-size: 28px; margin: 8px 0 4px; }
      .sub { opacity: .65; margin: 0 0 20px; line-height: 1.45; }
      #drop { border: 2px dashed #8e8e93; border-radius: 16px; padding: 36px 20px;
              text-align: center; cursor: pointer; background: rgba(120,120,128,.08);
              transition: border-color .15s, background .15s; }
      #drop.over { border-color: #0a84ff; background: rgba(10,132,255,.12); }
      #drop strong { font-size: 18px; display: block; margin-bottom: 6px; }
      #drop span { opacity: .65; font-size: 14px; line-height: 1.45; display: block; }
      input[type=file] { display: none; }
      button { font: inherit; font-weight: 600; border: 0; border-radius: 12px;
               padding: 13px 22px; background: #0a84ff; color: #fff; cursor: pointer; }
      button:disabled { opacity: .45; cursor: default; }
      #actions { margin: 18px 0 6px; display: flex; gap: 12px; align-items: center; }
      #totalWrap { display: none; margin: 18px 0 4px; }
      .bar { height: 10px; border-radius: 5px; background: rgba(120,120,128,.25); overflow: hidden; }
      .bar > div { height: 100%; width: 0%; background: #0a84ff; border-radius: 5px;
                   transition: width .2s; }
      .bar.done > div { background: #30d158; }
      .bar.failed > div { background: #ff453a; }
      #totalLabel { font-size: 14px; opacity: .75; margin-top: 6px; }
      ul { list-style: none; padding: 0; margin: 14px 0 0; }
      li { background: rgba(120,120,128,.10); border-radius: 14px; padding: 14px 16px;
           margin-bottom: 10px; }
      .name { font-weight: 600; word-break: break-all; }
      .meta { font-size: 13px; opacity: .7; margin: 3px 0 9px; }
      .status { font-size: 14px; margin-top: 8px; }
      .status.ok { color: #248a3d; }
      .status.err { color: #d70015; }
      @media (prefers-color-scheme: dark) {
        .status.ok { color: #30d158; } .status.err { color: #ff6961; }
      }
      #summary { margin-top: 18px; font-weight: 600; line-height: 1.5; }
    </style>
    </head>
    <body>
    <main>
      <h1>🎬 Aman Video</h1>
      <p class="sub">Upload video's naar je iPhone via wifi. Zorg dat dit apparaat en je iPhone op hetzelfde wifi-netwerk zitten en houd Aman Video open tot alles klaar is.</p>

      <div id="drop" role="button" tabindex="0">
        <strong>Kies video's of sleep ze hierheen</strong>
        <span>Meerdere bestanden tegelijk kan. Ondersteund: MP4, MOV, M4V en 3GP.<br>MKV, AVI en WebM kan iOS niet afspelen; zet die eerst om naar MP4.</span>
      </div>
      <input id="picker" type="file" multiple accept=".mp4,.mov,.m4v,.3gp,video/mp4,video/quicktime,video/x-m4v,video/3gpp">

      <div id="actions">
        <button id="uploadBtn" disabled>Uploaden</button>
        <span id="chosen" class="sub" style="margin:0"></span>
      </div>

      <div id="totalWrap">
        <div class="bar" id="totalBar"><div></div></div>
        <div id="totalLabel"></div>
      </div>

      <ul id="list"></ul>
      <p id="summary"></p>
    </main>

    <script>
    (function () {
      var allowed = ["mp4", "mov", "m4v", "3gp"];
      var queue = [];      // {file, row, barFill, bar, status, state}
      var uploading = false;

      var drop = document.getElementById("drop");
      var picker = document.getElementById("picker");
      var uploadBtn = document.getElementById("uploadBtn");
      var chosen = document.getElementById("chosen");
      var list = document.getElementById("list");
      var totalWrap = document.getElementById("totalWrap");
      var totalBar = document.getElementById("totalBar");
      var totalFill = totalBar.firstElementChild;
      var totalLabel = document.getElementById("totalLabel");
      var summary = document.getElementById("summary");

      function formatBytes(bytes) {
        if (bytes >= 1e9) return (bytes / 1e9).toFixed(1).replace(".", ",") + " GB";
        if (bytes >= 1e6) return (bytes / 1e6).toFixed(1).replace(".", ",") + " MB";
        if (bytes >= 1e3) return Math.round(bytes / 1e3) + " KB";
        return bytes + " bytes";
      }

      function extensionOf(name) {
        var dot = name.lastIndexOf(".");
        return dot >= 0 ? name.slice(dot + 1).toLowerCase() : "";
      }

      function refreshChosen() {
        var waiting = queue.filter(function (item) { return item.state === "waiting"; });
        var bytes = waiting.reduce(function (sum, item) { return sum + item.file.size; }, 0);
        chosen.textContent = waiting.length
          ? waiting.length + " bestand(en) klaar om te uploaden (" + formatBytes(bytes) + ")"
          : "";
        uploadBtn.disabled = uploading || waiting.length === 0;
      }

      function addFiles(fileList) {
        Array.prototype.forEach.call(fileList, function (file) {
          var row = document.createElement("li");
          var name = document.createElement("div");
          name.className = "name";
          name.textContent = file.name;
          var meta = document.createElement("div");
          meta.className = "meta";
          meta.textContent = formatBytes(file.size);
          var bar = document.createElement("div");
          bar.className = "bar";
          var fill = document.createElement("div");
          bar.appendChild(fill);
          var status = document.createElement("div");
          status.className = "status";
          row.appendChild(name);
          row.appendChild(meta);
          row.appendChild(bar);
          row.appendChild(status);
          list.appendChild(row);

          var item = { file: file, bar: bar, fill: fill, status: status, state: "waiting" };
          if (allowed.indexOf(extensionOf(file.name)) === -1) {
            item.state = "rejected";
            bar.className = "bar failed";
            fill.style.width = "100%";
            status.className = "status err";
            status.textContent = "Niet ondersteund. Alleen MP4, MOV, M4V en 3GP kunnen worden toegevoegd; zet MKV, AVI of WebM eerst om naar MP4.";
          } else if (file.size === 0) {
            item.state = "rejected";
            bar.className = "bar failed";
            fill.style.width = "100%";
            status.className = "status err";
            status.textContent = "Dit bestand is leeg en wordt niet geüpload.";
          } else {
            status.textContent = "Klaar om te uploaden";
          }
          queue.push(item);
        });
        summary.textContent = "";
        refreshChosen();
      }

      drop.addEventListener("click", function () { picker.click(); });
      drop.addEventListener("keydown", function (event) {
        if (event.key === "Enter" || event.key === " ") { event.preventDefault(); picker.click(); }
      });
      picker.addEventListener("change", function () {
        addFiles(picker.files);
        picker.value = "";
      });
      ["dragenter", "dragover"].forEach(function (type) {
        drop.addEventListener(type, function (event) {
          event.preventDefault();
          drop.classList.add("over");
        });
      });
      ["dragleave", "drop"].forEach(function (type) {
        drop.addEventListener(type, function (event) {
          event.preventDefault();
          drop.classList.remove("over");
        });
      });
      drop.addEventListener("drop", function (event) {
        if (event.dataTransfer) addFiles(event.dataTransfer.files);
      });

      window.addEventListener("beforeunload", function (event) {
        if (uploading) { event.preventDefault(); event.returnValue = ""; }
      });

      function uploadOne(item, onLoaded) {
        return new Promise(function (resolve) {
          var xhr = new XMLHttpRequest();
          xhr.open("POST", "/upload");
          xhr.setRequestHeader("X-Filename", encodeURIComponent(item.file.name));
          xhr.setRequestHeader("Content-Type", "application/octet-stream");
          item.state = "uploading";
          item.status.className = "status";
          item.status.textContent = "Uploaden… 0%";

          xhr.upload.addEventListener("progress", function (event) {
            if (!event.lengthComputable) return;
            var pct = Math.round(event.loaded / event.total * 100);
            item.fill.style.width = pct + "%";
            item.status.textContent = "Uploaden… " + pct + "% (" +
              formatBytes(event.loaded) + " van " + formatBytes(event.total) + ")";
            onLoaded(event.loaded);
          });
          xhr.addEventListener("load", function () {
            var message = "";
            try { message = JSON.parse(xhr.responseText).message || ""; } catch (e) { }
            if (xhr.status >= 200 && xhr.status < 300) {
              item.state = "done";
              item.bar.className = "bar done";
              item.fill.style.width = "100%";
              item.status.className = "status ok";
              item.status.textContent = "✓ Ontvangen door je iPhone. De app voegt de video toe aan je bibliotheek.";
            } else {
              item.state = "failed";
              item.bar.className = "bar failed";
              item.status.className = "status err";
              item.status.textContent = message ||
                "Uploaden is mislukt (fout " + xhr.status + "). Probeer het opnieuw.";
            }
            resolve();
          });
          xhr.addEventListener("error", function () {
            item.state = "failed";
            item.bar.className = "bar failed";
            item.status.className = "status err";
            item.status.textContent = "Verbinding mislukt. Controleer of beide apparaten op hetzelfde wifi zitten en of Wi-Fi Transfer nog aanstaat in de app.";
            resolve();
          });
          xhr.addEventListener("abort", function () {
            item.state = "failed";
            item.bar.className = "bar failed";
            item.status.className = "status err";
            item.status.textContent = "Upload afgebroken.";
            resolve();
          });
          xhr.send(item.file);
        });
      }

      uploadBtn.addEventListener("click", function () {
        if (uploading) return;
        var waiting = queue.filter(function (item) { return item.state === "waiting"; });
        if (!waiting.length) return;
        uploading = true;
        summary.textContent = "";
        refreshChosen();

        var totalBytes = waiting.reduce(function (sum, item) { return sum + item.file.size; }, 0);
        var completedBytes = 0;
        totalWrap.style.display = "block";
        totalBar.className = "bar";

        function updateTotal(currentLoaded) {
          var loaded = completedBytes + currentLoaded;
          var pct = totalBytes > 0 ? Math.round(loaded / totalBytes * 100) : 100;
          totalFill.style.width = pct + "%";
          totalLabel.textContent = "Totaal: " + pct + "% (" +
            formatBytes(Math.min(loaded, totalBytes)) + " van " + formatBytes(totalBytes) + ")";
        }
        updateTotal(0);

        var chain = Promise.resolve();
        waiting.forEach(function (item) {
          chain = chain.then(function () {
            return uploadOne(item, updateTotal).then(function () {
              completedBytes += item.file.size;
              updateTotal(0);
            });
          });
        });
        chain.then(function () {
          uploading = false;
          var done = queue.filter(function (item) { return item.state === "done"; }).length;
          var failed = queue.filter(function (item) {
            return item.state === "failed" || item.state === "rejected";
          }).length;
          totalBar.className = failed ? "bar failed" : "bar done";
          summary.textContent = done
            ? "Klaar! " + done + " video('s) ontvangen" +
              (failed ? ", " + failed + " niet gelukt (zie hierboven)." : ".") +
              " Kijk in Aman Video; daar zie je ze in je bibliotheek."
            : "Er is niets geüpload. Zie de meldingen hierboven en probeer het opnieuw.";
          refreshChosen();
        });
      });
    })();
    </script>
    </body>
    </html>
    """
}

import Foundation
import Combine

// DLNA-casting: stuurt de tv aan via SOAP (AVTransport + RenderingControl)
// en serveert het bestand via de lokale HTTP-server.

@MainActor
final class CastController: ObservableObject {
    enum CastState: Equatable {
        case idle
        case connecting(String)
        case playing(String)
        case paused(String)
        case failed(String)
    }

    @Published private(set) var state: CastState = .idle
    @Published private(set) var castingItemID: UUID?
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var volume: Double = 20
    @Published private(set) var hasVolumeControl = false

    var urlProvider: ((VideoItem) -> URL)?
    var onPositionUpdate: ((UUID, Double) -> Void)?

    private let server = LocalMediaServer()
    private var device: DLNADevice?
    private var pollTask: Task<Void, Never>?

    var isCasting: Bool {
        switch state {
        case .connecting, .playing, .paused: return true
        case .idle, .failed: return false
        }
    }

    var deviceName: String? { device?.name }

    // MARK: - Starten

    func cast(item: VideoItem, to device: DLNADevice) async {
        await stopCasting(sendStop: true)
        self.device = device
        castingItemID = item.id
        duration = item.duration
        position = 0
        state = .connecting(device.name)

        guard let fileURL = urlProvider?(item) else {
            state = .failed("Het videobestand kon niet worden gevonden.")
            return
        }
        guard let ip = DLNADiscovery.localIPAddress() else {
            state = .failed("Geen wifi-verbinding gevonden. Verbind je iPhone met hetzelfde wifi-netwerk als de tv.")
            return
        }

        let ext = fileURL.pathExtension.lowercased().isEmpty ? "mp4" : fileURL.pathExtension.lowercased()
        let mime = Self.mimeType(forExtension: ext)

        do {
            let port = try await server.start(fileURL: fileURL, contentType: mime)
            let mediaURL = "http://\(ip):\(port)/video.\(ext)"
            let metadata = Self.didlMetadata(item: item, mediaURL: mediaURL, mimeType: mime)

            _ = try await soap(
                controlURL: device.avTransportControlURL,
                serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "SetAVTransportURI",
                arguments: "<InstanceID>0</InstanceID>"
                    + "<CurrentURI>\(DLNAXML.escape(mediaURL))</CurrentURI>"
                    + "<CurrentURIMetaData>\(DLNAXML.escape(metadata))</CurrentURIMetaData>"
            )
            _ = try await soap(
                controlURL: device.avTransportControlURL,
                serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "Play",
                arguments: "<InstanceID>0</InstanceID><Speed>1</Speed>"
            )

            state = .playing(device.name)
            hasVolumeControl = device.renderingControlURL != nil
            if hasVolumeControl {
                await fetchVolume()
            }
            startPolling()
        } catch {
            server.stop()
            state = .failed("Verbinden met \(device.name) is mislukt. Controleer of de tv aan staat en op hetzelfde wifi-netwerk zit als je iPhone, en probeer het opnieuw.")
        }
    }

    // MARK: - Bediening tijdens het casten

    func togglePlayPause() async {
        guard let device = device else { return }
        do {
            if case .playing = state {
                _ = try await soap(
                    controlURL: device.avTransportControlURL,
                    serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
                    action: "Pause",
                    arguments: "<InstanceID>0</InstanceID>"
                )
                state = .paused(device.name)
            } else if case .paused = state {
                _ = try await soap(
                    controlURL: device.avTransportControlURL,
                    serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
                    action: "Play",
                    arguments: "<InstanceID>0</InstanceID><Speed>1</Speed>"
                )
                state = .playing(device.name)
            }
        } catch {
            state = .failed("De tv reageerde niet. Controleer de verbinding en probeer het opnieuw.")
        }
    }

    func seek(to seconds: Double) async {
        guard let device = device else { return }
        let target = Self.formatTime(seconds)
        position = seconds
        _ = try? await soap(
            controlURL: device.avTransportControlURL,
            serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
            action: "Seek",
            arguments: "<InstanceID>0</InstanceID><Unit>REL_TIME</Unit><Target>\(target)</Target>"
        )
    }

    func setVolume(_ value: Double) async {
        guard let device = device, let controlURL = device.renderingControlURL else { return }
        volume = value
        _ = try? await soap(
            controlURL: controlURL,
            serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
            action: "SetVolume",
            arguments: "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>\(Int(value.rounded()))</DesiredVolume>"
        )
    }

    func stopCasting(sendStop: Bool = true) async {
        pollTask?.cancel()
        pollTask = nil
        if let itemID = castingItemID {
            onPositionUpdate?(itemID, position)
        }
        if sendStop, let device = device, isCasting {
            _ = try? await soap(
                controlURL: device.avTransportControlURL,
                serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
                action: "Stop",
                arguments: "<InstanceID>0</InstanceID>"
            )
        }
        server.stop()
        device = nil
        castingItemID = nil
        hasVolumeControl = false
        if state != .idle {
            state = .idle
        }
    }

    // MARK: - Voortgang ophalen

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.pollOnce()
            }
        }
    }

    private func pollOnce() async {
        guard let device = device, isCasting else { return }
        if let response = try? await soap(
            controlURL: device.avTransportControlURL,
            serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
            action: "GetPositionInfo",
            arguments: "<InstanceID>0</InstanceID>"
        ) {
            if let relTime = DLNAXML.tagValue("RelTime", in: response),
               let seconds = Self.parseTime(relTime) {
                position = seconds
            }
            if let trackDuration = DLNAXML.tagValue("TrackDuration", in: response),
               let seconds = Self.parseTime(trackDuration), seconds > 0 {
                duration = seconds
            }
        }
        if let response = try? await soap(
            controlURL: device.avTransportControlURL,
            serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
            action: "GetTransportInfo",
            arguments: "<InstanceID>0</InstanceID>"
        ), let transportState = DLNAXML.tagValue("CurrentTransportState", in: response) {
            switch transportState.uppercased() {
            case "PLAYING":
                if case .paused = state { state = .playing(device.name) }
            case "PAUSED_PLAYBACK":
                if case .playing = state { state = .paused(device.name) }
            case "STOPPED":
                // Video afgelopen of op de tv gestopt.
                if position > 1 {
                    await stopCasting(sendStop: false)
                }
            default:
                break
            }
        }
    }

    private func fetchVolume() async {
        guard let device = device, let controlURL = device.renderingControlURL else { return }
        if let response = try? await soap(
            controlURL: controlURL,
            serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
            action: "GetVolume",
            arguments: "<InstanceID>0</InstanceID><Channel>Master</Channel>"
        ), let value = DLNAXML.tagValue("CurrentVolume", in: response),
           let parsed = Double(value) {
            volume = parsed
        }
    }

    // MARK: - SOAP

    private func soap(controlURL: URL, serviceType: String, action: String, arguments: String) async throws -> String {
        let body = "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">"
            + "<s:Body>"
            + "<u:\(action) xmlns:u=\"\(serviceType)\">\(arguments)</u:\(action)>"
            + "</s:Body></s:Envelope>"

        var request = URLRequest(url: controlURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data(body.utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }

    // MARK: - Helpers

    nonisolated private static func mimeType(forExtension ext: String) -> String {
        switch ext {
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "3gp": return "video/3gpp"
        default: return "video/mp4"
        }
    }

    nonisolated private static func didlMetadata(item: VideoItem, mediaURL: String, mimeType: String) -> String {
        let protocolInfo = "http-get:*:\(mimeType):DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000"
        let durationText = formatTime(item.duration) + ".000"
        return "<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" "
            + "xmlns:dc=\"http://purl.org/dc/elements/1.1/\" "
            + "xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\">"
            + "<item id=\"0\" parentID=\"-1\" restricted=\"1\">"
            + "<dc:title>\(DLNAXML.escape(item.title))</dc:title>"
            + "<upnp:class>object.item.videoItem</upnp:class>"
            + "<res protocolInfo=\"\(protocolInfo)\" size=\"\(item.fileSize)\" duration=\"\(durationText)\">\(DLNAXML.escape(mediaURL))</res>"
            + "</item></DIDL-Lite>"
    }

    nonisolated static func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    nonisolated static func parseTime(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else { return nil }
        return h * 3600 + m * 60 + s
    }
}

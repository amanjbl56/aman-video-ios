import Foundation
import Combine
import Darwin

// DLNA/UPnP-ontdekking via SSDP, zodat de app smart tv's vindt
// (Samsung, LG, Sony, Philips, …) zonder iets op de tv te installeren.

struct DLNADevice: Identifiable, Equatable {
    var id: String
    var name: String
    var manufacturer: String
    var modelName: String
    var location: URL
    var avTransportControlURL: URL
    var renderingControlURL: URL?

    var isSamsung: Bool {
        manufacturer.lowercased().contains("samsung")
            || name.lowercased().contains("samsung")
            || modelName.lowercased().contains("samsung")
    }

    var subtitle: String {
        [manufacturer, modelName]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

enum DLNAXML {
    static func tagValue(_ tag: String, in xml: String) -> String? {
        let pattern = "<\(tag)(?:\\s[^>]*)?>(.*?)</\(tag)>"
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return nil }
        let range = NSRange(xml.startIndex..., in: xml)
        guard let match = regex.firstMatch(in: xml, range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: xml) else { return nil }
        let raw = String(xml[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : decodeEntities(raw)
    }

    static func serviceBlocks(in xml: String) -> [String] {
        let pattern = "<service>(.*?)</service>"
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return [] }
        let range = NSRange(xml.startIndex..., in: xml)
        return regex.matches(in: xml, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let blockRange = Range(match.range(at: 1), in: xml) else { return nil }
            return String(xml[blockRange])
        }
    }

    static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

@MainActor
final class DLNADiscovery: ObservableObject {
    @Published private(set) var devices: [DLNADevice] = []
    @Published private(set) var isSearching = false

    func search() async {
        guard !isSearching else { return }
        isSearching = true
        defer { isSearching = false }

        let locations = await Task.detached(priority: .userInitiated) {
            Self.ssdpSearch()
        }.value

        var found: [DLNADevice] = []
        for location in locations {
            if let device = await Self.fetchDevice(location: location),
               !found.contains(where: { $0.id == device.id }) {
                found.append(device)
            }
        }
        // Samsung bovenaan, daarna alfabetisch.
        devices = found.sorted { lhs, rhs in
            if lhs.isSamsung != rhs.isSamsung { return lhs.isSamsung }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - SSDP (UDP multicast 239.255.255.250:1900)

    nonisolated private static func ssdpSearch() -> [URL] {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var ttl: Int32 = 2
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<Int32>.size))

        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = UInt16(1900).bigEndian
        destination.sin_addr.s_addr = inet_addr("239.255.255.250")

        let searchTargets = [
            "urn:schemas-upnp-org:device:MediaRenderer:1",
            "ssdp:all"
        ]
        for target in searchTargets {
            let message = "M-SEARCH * HTTP/1.1\r\n"
                + "HOST: 239.255.255.250:1900\r\n"
                + "MAN: \"ssdp:discover\"\r\n"
                + "MX: 2\r\n"
                + "ST: \(target)\r\n"
                + "\r\n"
            let bytes = Array(message.utf8)
            for _ in 0..<2 {
                bytes.withUnsafeBytes { buffer in
                    withUnsafePointer(to: &destination) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                            _ = sendto(fd, buffer.baseAddress, bytes.count, 0,
                                       address, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }

        var locations: [URL] = []
        var seen = Set<String>()
        let deadline = Date().addingTimeInterval(4)
        var buffer = [UInt8](repeating: 0, count: 8192)

        while Date() < deadline {
            let received = recv(fd, &buffer, buffer.count, 0)
            guard received > 0 else { continue }
            let response = String(decoding: buffer[0..<received], as: UTF8.self)
            for line in response.components(separatedBy: "\r\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2,
                      parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "location"
                else { continue }
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                if !seen.contains(value), let url = URL(string: value) {
                    seen.insert(value)
                    locations.append(url)
                }
            }
        }
        return locations
    }

    // MARK: - Device description ophalen en parsen

    nonisolated private static func fetchDevice(location: URL) async -> DLNADevice? {
        var request = URLRequest(url: location)
        request.timeoutInterval = 5
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else { return nil }

        let xml = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""

        let name = DLNAXML.tagValue("friendlyName", in: xml) ?? "Smart TV"
        let manufacturer = DLNAXML.tagValue("manufacturer", in: xml) ?? ""
        let modelName = DLNAXML.tagValue("modelName", in: xml) ?? ""
        let udn = DLNAXML.tagValue("UDN", in: xml) ?? location.absoluteString

        // Basis-URL voor relatieve controlURL's.
        var baseURL = location
        if let urlBase = DLNAXML.tagValue("URLBase", in: xml),
           let parsed = URL(string: urlBase) {
            baseURL = parsed
        }

        var avTransport: URL?
        var renderingControl: URL?
        for block in DLNAXML.serviceBlocks(in: xml) {
            guard let serviceType = DLNAXML.tagValue("serviceType", in: block),
                  let controlPath = DLNAXML.tagValue("controlURL", in: block) else { continue }
            let resolved = URL(string: controlPath, relativeTo: baseURL)?.absoluteURL
            if serviceType.contains("AVTransport") {
                avTransport = resolved
            } else if serviceType.contains("RenderingControl") {
                renderingControl = resolved
            }
        }

        guard let avTransportURL = avTransport else { return nil }
        return DLNADevice(
            id: udn,
            name: name,
            manufacturer: manufacturer,
            modelName: modelName,
            location: location,
            avTransportControlURL: avTransportURL,
            renderingControlURL: renderingControl
        )
    }

    // MARK: - Lokaal IP-adres (wifi) van de iPhone

    nonisolated static func localIPAddress() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }

        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        var fallback: String?
        while let current = pointer {
            let interface = current.pointee
            if let address = interface.ifa_addr,
               address.pointee.sa_family == sa_family_t(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var addr = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                if let cString = inet_ntoa(addr.sin_addr) {
                    let ip = String(cString: cString)
                    if name == "en0" {
                        return ip
                    }
                    if fallback == nil, !ip.hasPrefix("169.254") {
                        fallback = ip
                    }
                }
            }
            pointer = interface.ifa_next
        }
        return fallback
    }
}

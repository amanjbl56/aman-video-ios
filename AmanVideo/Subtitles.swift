import Foundation

// Eenvoudige SRT-ondertiteling: parser + opzoeken van de actieve regel.

struct SubtitleCue: Equatable {
    var start: Double   // seconden
    var end: Double
    var text: String
}

enum SRTParser {
    static func parse(_ content: String) -> [SubtitleCue] {
        // Normaliseer regeleindes en verwijder een eventuele BOM.
        var text = content.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        var cues: [SubtitleCue] = []
        let blocks = text.components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let timeIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let parts = lines[timeIndex].components(separatedBy: "-->")
            guard parts.count == 2,
                  let start = parseTimestamp(parts[0]),
                  let end = parseTimestamp(parts[1]) else { continue }
            let bodyLines = Array(lines[(timeIndex + 1)...])
            guard !bodyLines.isEmpty else { continue }
            let body = bodyLines.joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            cues.append(SubtitleCue(start: start, end: end, text: body))
        }
        return cues.sorted { $0.start < $1.start }
    }

    static func parseFile(at url: URL) -> [SubtitleCue] {
        // Probeer UTF-8, val terug op Latin-1 (veel .srt-bestanden).
        if let content = try? String(contentsOf: url, encoding: .utf8) {
            return parse(content)
        }
        if let content = try? String(contentsOf: url, encoding: .isoLatin1) {
            return parse(content)
        }
        return []
    }

    // "00:01:23,456" of "00:01:23.456"
    private static func parseTimestamp(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        let parts = cleaned.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else { return nil }
        return h * 3600 + m * 60 + s
    }

    static func cue(at time: Double, in cues: [SubtitleCue]) -> String? {
        // Binair zoeken op starttijd, daarna controleren op eindtijd.
        var low = 0
        var high = cues.count - 1
        var candidate: SubtitleCue?
        while low <= high {
            let mid = (low + high) / 2
            if cues[mid].start <= time {
                candidate = cues[mid]
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let cue = candidate, time <= cue.end else { return nil }
        return cue.text
    }
}

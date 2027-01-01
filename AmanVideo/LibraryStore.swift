import Foundation
import Combine
import AVFoundation
import UIKit

// Bibliotheek: video's persistent in Documents/Videos, metadata als JSON,
// miniaturen gecachet in Documents/Thumbnails, ondertitels in Documents/Subtitles.

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var videos: [VideoItem] = []
    @Published var isImporting = false
    @Published var importStatus: String?
    @Published var errorMessage: String?

    private let fileManager = FileManager.default

    private var documentsURL: URL {
        fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    var videosDirectory: URL { documentsURL.appendingPathComponent("Videos", isDirectory: true) }
    var thumbnailsDirectory: URL { documentsURL.appendingPathComponent("Thumbnails", isDirectory: true) }
    var subtitlesDirectory: URL { documentsURL.appendingPathComponent("Subtitles", isDirectory: true) }
    private var metadataURL: URL { documentsURL.appendingPathComponent("library.json") }

    init() {
        for dir in [videosDirectory, thumbnailsDirectory, subtitlesDirectory] {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        load()
    }

    // MARK: - Paden

    func videoURL(for item: VideoItem) -> URL {
        videosDirectory.appendingPathComponent(item.fileName)
    }

    func thumbnailURL(for item: VideoItem) -> URL {
        thumbnailsDirectory.appendingPathComponent("\(item.id.uuidString).jpg")
    }

    func subtitleURL(for item: VideoItem) -> URL? {
        guard let name = item.subtitleFileName else { return nil }
        return subtitlesDirectory.appendingPathComponent(name)
    }

    func subtitle2URL(for item: VideoItem) -> URL? {
        guard let name = item.subtitle2FileName else { return nil }
        return subtitlesDirectory.appendingPathComponent(name)
    }

    var totalSize: Int64 { videos.reduce(0) { $0 + $1.fileSize } }

    func item(withID id: UUID) -> VideoItem? {
        videos.first { $0.id == id }
    }

    // MARK: - Laden / bewaren

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([VideoItem].self, from: data) else {
            videos = []
            return
        }
        // Verwijder items waarvan het bestand verdwenen is.
        videos = decoded.filter { fileManager.fileExists(atPath: videoURL(for: $0).path) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(videos) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }

    // MARK: - Importeren

    /// Importeer klaargezette bestanden (al gekopieerd naar een tijdelijke map).
    /// Niet-afspeelbare formaten worden geweigerd met een Nederlandse melding.
    func importStagedFiles(_ staged: [(url: URL, title: String)]) async {
        guard !staged.isEmpty else { return }
        isImporting = true
        var failedNames: [String] = []

        for (index, entry) in staged.enumerated() {
            importStatus = staged.count > 1
                ? "Video \(index + 1) van \(staged.count) importeren…"
                : "Video importeren…"

            let ext = entry.url.pathExtension.isEmpty ? "mp4" : entry.url.pathExtension.lowercased()
            let id = UUID()
            let fileName = "\(id.uuidString).\(ext)"
            let destination = videosDirectory.appendingPathComponent(fileName)

            do {
                if fileManager.fileExists(atPath: destination.path) {
                    try fileManager.removeItem(at: destination)
                }
                try fileManager.copyItem(at: entry.url, to: destination)
            } catch {
                failedNames.append(entry.title)
                continue
            }
            try? fileManager.removeItem(at: entry.url)

            // Controleer of iOS dit formaat echt kan afspelen.
            let probe = await Self.probeVideo(at: destination)
            guard let probe = probe else {
                try? fileManager.removeItem(at: destination)
                failedNames.append(entry.title)
                continue
            }

            let size = (try? fileManager.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
            let cleanTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let item = VideoItem(
                id: id,
                title: cleanTitle.isEmpty ? "Video" : cleanTitle,
                fileName: fileName,
                dateAdded: Date(),
                duration: probe.duration,
                fileSize: size,
                width: probe.width,
                height: probe.height,
                lastPosition: 0,
                subtitleFileName: nil
            )
            videos.insert(item, at: 0)
            save()
            await makeThumbnail(for: item)
        }

        isImporting = false
        importStatus = nil

        if !failedNames.isEmpty {
            let names = failedNames.joined(separator: ", ")
            errorMessage = "Deze video('s) konden niet worden geïmporteerd omdat iOS het formaat niet kan afspelen: \(names).\n\nOndersteund in deze versie: MP4, MOV, M4V en 3GP (ook 4K en HDR als je iPhone dat kan). MKV, AVI en WebM worden nog niet ondersteund; zet die eerst om naar MP4."
        }
    }

    private struct ProbeResult {
        var duration: Double
        var width: Int
        var height: Int
    }

    nonisolated private static func probeVideo(at url: URL) async -> ProbeResult? {
        let asset = AVURLAsset(url: url)
        do {
            let playable = try await asset.load(.isPlayable)
            guard playable else { return nil }
            let duration = try await asset.load(.duration)
            let seconds = CMTimeGetSeconds(duration)
            guard seconds.isFinite, seconds > 0 else { return nil }
            var width = 0
            var height = 0
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let transformed = size.applying(transform)
                width = Int(abs(transformed.width).rounded())
                height = Int(abs(transformed.height).rounded())
            }
            return ProbeResult(duration: seconds, width: width, height: height)
        } catch {
            return nil
        }
    }

    private func makeThumbnail(for item: VideoItem) async {
        let destination = thumbnailURL(for: item)
        guard !fileManager.fileExists(atPath: destination.path) else { return }
        let asset = AVURLAsset(url: videoURL(for: item))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        let time = CMTime(seconds: min(1.0, max(item.duration / 2, 0)), preferredTimescale: 600)
        do {
            let (image, _) = try await generator.image(at: time)
            if let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.8) {
                try? data.write(to: destination, options: .atomic)
                // Forceer hertekenen van de kaart met de nieuwe miniatuur.
                objectWillChange.send()
            }
        } catch {
            // Geen miniatuur is geen probleem; de kaart toont dan een icoon.
        }
    }

    // MARK: - Bewerken

    func rename(_ item: VideoItem, to newTitle: String) {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = videos.firstIndex(where: { $0.id == item.id }) else { return }
        videos[index].title = clean
        save()
    }

    func delete(_ item: VideoItem) {
        try? fileManager.removeItem(at: videoURL(for: item))
        try? fileManager.removeItem(at: thumbnailURL(for: item))
        if let subtitle = subtitleURL(for: item) {
            try? fileManager.removeItem(at: subtitle)
        }
        if let subtitle2 = subtitle2URL(for: item) {
            try? fileManager.removeItem(at: subtitle2)
        }
        videos.removeAll { $0.id == item.id }
        save()
    }

    func updatePosition(itemID: UUID, seconds: Double) {
        guard let index = videos.firstIndex(where: { $0.id == itemID }) else { return }
        let duration = videos[index].duration
        var position = max(seconds, 0)
        var watched = videos[index].watched
        if duration > 0, position >= duration - 5 {
            position = 0 // (bijna) uitgekeken: volgende keer vanaf het begin
            watched = true
        }
        guard abs(videos[index].lastPosition - position) > 0.5 || videos[index].watched != watched else { return }
        videos[index].lastPosition = position
        videos[index].watched = watched
        save()
    }

    /// Koppel een .srt-bestand aan een video (eerste of tweede spoor).
    @discardableResult
    func attachSubtitle(stagedURL: URL, to item: VideoItem, second: Bool = false) -> Bool {
        guard let index = videos.firstIndex(where: { $0.id == item.id }) else { return false }
        let fileName = second ? "\(item.id.uuidString)-2.srt" : "\(item.id.uuidString).srt"
        let destination = subtitlesDirectory.appendingPathComponent(fileName)
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: stagedURL, to: destination)
        } catch {
            return false
        }
        try? fileManager.removeItem(at: stagedURL)
        // Controleer dat het echt een leesbaar SRT-bestand is.
        let cues = SRTParser.parseFile(at: destination)
        guard !cues.isEmpty else {
            try? fileManager.removeItem(at: destination)
            errorMessage = "Dit ondertitelbestand kon niet worden gelezen. Kies een geldig .srt-bestand."
            return false
        }
        if second {
            videos[index].subtitle2FileName = fileName
        } else {
            videos[index].subtitleFileName = fileName
        }
        save()
        return true
    }

    func removeSubtitle(from item: VideoItem, second: Bool = false) {
        guard let index = videos.firstIndex(where: { $0.id == item.id }) else { return }
        if second {
            if let subtitle = subtitle2URL(for: item) {
                try? fileManager.removeItem(at: subtitle)
            }
            videos[index].subtitle2FileName = nil
        } else {
            if let subtitle = subtitleURL(for: item) {
                try? fileManager.removeItem(at: subtitle)
            }
            videos[index].subtitleFileName = nil
        }
        save()
    }

    // MARK: - Opruimen (Opslaggebruik)

    var watchedVideos: [VideoItem] { videos.filter { $0.watched } }

    func deleteWatched() {
        for item in watchedVideos {
            delete(item)
        }
    }

    func deleteAll() {
        for item in videos {
            try? fileManager.removeItem(at: videoURL(for: item))
            try? fileManager.removeItem(at: thumbnailURL(for: item))
            if let subtitle = subtitleURL(for: item) {
                try? fileManager.removeItem(at: subtitle)
            }
            if let subtitle2 = subtitle2URL(for: item) {
                try? fileManager.removeItem(at: subtitle2)
            }
        }
        videos = []
        save()
    }

    func clearThumbnails() {
        if let files = try? fileManager.contentsOfDirectory(at: thumbnailsDirectory, includingPropertiesForKeys: nil) {
            for file in files {
                try? fileManager.removeItem(at: file)
            }
        }
        objectWillChange.send()
        // Miniaturen opnieuw maken op de achtergrond.
        Task {
            for item in videos {
                await makeThumbnail(for: item)
            }
        }
    }

    // MARK: - Video via URL downloaden

    @Published var downloadProgress: Double?

    /// Download een video van een directe link naar de bibliotheek.
    func downloadVideo(from url: URL) async {
        guard downloadProgress == nil else { return }
        downloadProgress = 0
        isImporting = true
        importStatus = "Video downloaden…"

        let delegate = DownloadDelegate { [weak self] fraction in
            Task { @MainActor in
                self?.downloadProgress = fraction
                self?.importStatus = "Video downloaden… \(Int(fraction * 100))%"
            }
        }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)

        do {
            let (tempURL, response) = try await delegate.download(session: session, url: url)
            let suggested = response.suggestedFilename ?? url.lastPathComponent
            var ext = (suggested as NSString).pathExtension.lowercased()
            if ext.isEmpty {
                ext = url.pathExtension.lowercased()
            }
            if ext.isEmpty { ext = "mp4" }
            let staging = fileManager.temporaryDirectory
                .appendingPathComponent("download-\(UUID().uuidString).\(ext)")
            try fileManager.moveItem(at: tempURL, to: staging)
            let title = (suggested as NSString).deletingPathExtension
            downloadProgress = nil
            await importStagedFiles([(url: staging, title: title.isEmpty ? "Video van URL" : title)])
        } catch {
            downloadProgress = nil
            isImporting = false
            importStatus = nil
            errorMessage = "Downloaden is mislukt. Controleer of de link direct naar een videobestand wijst (bijvoorbeeld eindigend op .mp4) en probeer het opnieuw."
        }
        session.finishTasksAndInvalidate()
    }
}

// Download-delegate met voortgang; verplaatst het bestand meteen uit de
// tijdelijke downloadlocatie voordat iOS het opruimt.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Double) -> Void
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?

    init(onProgress: @escaping (Double) -> Void) {
        self.onProgress = onProgress
    }

    func download(session: URLSession, url: URL) async throws -> (URL, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("dl-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: staging)
            if let response = downloadTask.response {
                continuation?.resume(returning: (staging, response))
            } else {
                continuation?.resume(throwing: URLError(.badServerResponse))
            }
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}

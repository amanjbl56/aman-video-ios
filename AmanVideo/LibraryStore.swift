import Foundation
import Combine
import AVFoundation
import UIKit

// Bibliotheek: video's persistent in Documents/Videos, metadata als JSON,
// miniaturen gecachet in Documents/Thumbnails, ondertitels in Documents/Subtitles.

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var videos: [VideoItem] = []
    @Published private(set) var folders: [VideoFolder] = []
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
    private var foldersURL: URL { documentsURL.appendingPathComponent("folders.json") }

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

    func folder(withID id: UUID?) -> VideoFolder? {
        guard let id = id else { return nil }
        return folders.first { $0.id == id }
    }

    /// Video's in een map; folderID nil = Library (root).
    func videos(in folderID: UUID?) -> [VideoItem] {
        videos.filter { $0.folderID == folderID }
    }

    /// Aantal video's en totale grootte van een map (nil = Library/root).
    func folderStats(for folderID: UUID?) -> (count: Int, totalSize: Int64) {
        let items = videos(in: folderID)
        return (items.count, items.reduce(0) { $0 + $1.fileSize })
    }

    // MARK: - Laden / bewaren

    private func load() {
        // Mappen staan in een apart bestand; v1-data blijft onaangetast.
        if let data = try? Data(contentsOf: foldersURL),
           let decoded = try? JSONDecoder().decode([VideoFolder].self, from: data) {
            folders = decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } else {
            folders = []
        }

        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([VideoItem].self, from: data) else {
            videos = []
            return
        }
        // Verwijder items waarvan het bestand verdwenen is.
        var loaded = decoded.filter { fileManager.fileExists(atPath: videoURL(for: $0).path) }
        var changed = loaded.count != decoded.count

        // Video's waarvan de map niet (meer) bestaat terug naar de Library.
        let knownFolderIDs = Set(folders.map { $0.id })
        for index in loaded.indices {
            if let folderID = loaded[index].folderID, !knownFolderIDs.contains(folderID) {
                loaded[index].folderID = nil
                changed = true
            }
        }

        // UUID-titels (uit Foto's/Bestanden) vervangen door een leesbare
        // naam op basis van de importdatum. Zelf hernoemde titels blijven.
        var usedTitles = Set(loaded.filter { !$0.hasUUIDTitle }.map { $0.title })
        for index in loaded.indices where loaded[index].hasUUIDTitle {
            let title = Self.uniqueTitle(
                base: Self.displayTitle(for: loaded[index].dateAdded),
                used: usedTitles
            )
            loaded[index].title = title
            usedTitles.insert(title)
            changed = true
        }

        videos = loaded
        if changed { save() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(videos) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }

    private func saveFolders() {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        try? data.write(to: foldersURL, options: .atomic)
    }

    /// Leesbare titel voor een video zonder echte naam, bv.
    /// "Video 1 jan 2027 19:38".
    static func displayTitle(for date: Date) -> String {
        "Video \(Format.dateTime(date))"
    }

    /// Voorkomt dubbele titels bij meerdere video's in dezelfde minuut:
    /// "Video …", "Video … (2)", "Video … (3)", …
    private static func uniqueTitle(base: String, used: Set<String>) -> String {
        guard used.contains(base) else { return base }
        var number = 2
        while used.contains("\(base) (\(number))") { number += 1 }
        return "\(base) (\(number))"
    }

    // MARK: - Mappen

    @discardableResult
    func createFolder(name: String) -> VideoFolder {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = clean.isEmpty ? "New Folder" : clean
        var unique = base
        var number = 2
        while folders.contains(where: { $0.name.localizedCaseInsensitiveCompare(unique) == .orderedSame }) {
            unique = "\(base) \(number)"
            number += 1
        }
        let folder = VideoFolder(id: UUID(), name: unique, createdAt: Date())
        folders.append(folder)
        folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        saveFolders()
        return folder
    }

    func renameFolder(id: UUID, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = clean
        folders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        saveFolders()
    }

    func renameFolder(_ folder: VideoFolder, to newName: String) {
        renameFolder(id: folder.id, to: newName)
    }

    /// Verwijder een map. deleteVideos false: de video's gaan terug naar
    /// de Library (root); true: de video's worden ook verwijderd.
    func deleteFolder(id: UUID, deleteVideos: Bool) {
        guard folders.contains(where: { $0.id == id }) else { return }
        if deleteVideos {
            delete(ids: Set(videos(in: id).map { $0.id }))
        } else {
            for index in videos.indices where videos[index].folderID == id {
                videos[index].folderID = nil
            }
            save()
        }
        folders.removeAll { $0.id == id }
        saveFolders()
    }

    func deleteFolder(_ folder: VideoFolder, deleteVideos: Bool) {
        deleteFolder(id: folder.id, deleteVideos: deleteVideos)
    }

    /// Verplaats video's naar een map; folderID nil = Library (root).
    func moveVideos(ids: Set<UUID>, to folderID: UUID?) {
        guard !ids.isEmpty else { return }
        // Onbekende map: naar de Library in plaats van nergens.
        let destination = folder(withID: folderID)?.id
        var changed = false
        for index in videos.indices where ids.contains(videos[index].id) {
            if videos[index].folderID != destination {
                videos[index].folderID = destination
                changed = true
            }
        }
        if changed { save() }
    }

    // MARK: - Importeren

    /// Importeer klaargezette bestanden (al gekopieerd naar een tijdelijke map)
    /// in de opgegeven map (nil = Library/root).
    /// Niet-afspeelbare formaten worden geweigerd met een Nederlandse melding.
    func importStagedFiles(_ staged: [(url: URL, title: String)], folderID: UUID? = nil) async {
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
            let importedAt = Date()
            let cleanTitle = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            // Geen titel of alleen een UUID (Foto's/Bestanden): leesbare
            // naam op basis van het importmoment.
            let title: String
            if cleanTitle.isEmpty || VideoItem.isUUIDTitle(cleanTitle) {
                title = Self.uniqueTitle(
                    base: Self.displayTitle(for: importedAt),
                    used: Set(videos.map { $0.title })
                )
            } else {
                title = cleanTitle
            }
            let item = VideoItem(
                id: id,
                title: title,
                fileName: fileName,
                dateAdded: importedAt,
                duration: probe.duration,
                fileSize: size,
                width: probe.width,
                height: probe.height,
                lastPosition: 0,
                subtitleFileName: nil,
                folderID: folder(withID: folderID)?.id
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
        delete(ids: [item.id])
    }

    /// Verwijder meerdere video's tegelijk (bestanden + metadata).
    func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        for item in videos where ids.contains(item.id) {
            try? fileManager.removeItem(at: videoURL(for: item))
            try? fileManager.removeItem(at: thumbnailURL(for: item))
            if let subtitle = subtitleURL(for: item) {
                try? fileManager.removeItem(at: subtitle)
            }
            if let subtitle2 = subtitle2URL(for: item) {
                try? fileManager.removeItem(at: subtitle2)
            }
        }
        videos.removeAll { ids.contains($0.id) }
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
        delete(ids: Set(watchedVideos.map { $0.id }))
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

    /// Download een video van een directe link naar de bibliotheek,
    /// in de opgegeven map (nil = Library/root).
    func downloadVideo(from url: URL, folderID: UUID? = nil) async {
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
            await importStagedFiles([(url: staging, title: title.isEmpty ? "Video van URL" : title)], folderID: folderID)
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

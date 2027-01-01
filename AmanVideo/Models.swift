import Foundation
import SwiftUI
import UIKit

// MARK: - Map in de bibliotheek

struct VideoFolder: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var createdAt: Date
}

// MARK: - Video-item in de bibliotheek

struct VideoItem: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var fileName: String
    var dateAdded: Date
    var duration: Double          // seconden
    var fileSize: Int64           // bytes (alleen intern; weergave is GB/MB/KB)
    var width: Int
    var height: Int
    var lastPosition: Double      // verder-kijken-positie in seconden
    var subtitleFileName: String?
    var subtitle2FileName: String?
    var watched: Bool
    /// Map waarin de video staat; nil = Library (root).
    /// Optioneel zodat v1-library.json (zonder dit veld) blijft decoderen.
    var folderID: UUID?

    var resolutionText: String? {
        guard width > 0, height > 0 else { return nil }
        return "\(width)×\(height)"
    }

    var isStarted: Bool {
        lastPosition > 5 && duration > 0 && lastPosition < duration - 15
    }

    var progressFraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(lastPosition / duration, 0), 1)
    }

    var remainingText: String {
        "\(Format.duration(max(duration - lastPosition, 0))) Left"
    }

    // Tolerant decoderen zodat oudere library.json-bestanden blijven werken.
    enum CodingKeys: String, CodingKey {
        case id, title, fileName, dateAdded, duration, fileSize
        case width, height, lastPosition, subtitleFileName, subtitle2FileName, watched
        case folderID
    }

    init(id: UUID, title: String, fileName: String, dateAdded: Date,
         duration: Double, fileSize: Int64, width: Int, height: Int,
         lastPosition: Double, subtitleFileName: String?,
         subtitle2FileName: String? = nil, watched: Bool = false,
         folderID: UUID? = nil) {
        self.id = id
        self.title = title
        self.fileName = fileName
        self.dateAdded = dateAdded
        self.duration = duration
        self.fileSize = fileSize
        self.width = width
        self.height = height
        self.lastPosition = lastPosition
        self.subtitleFileName = subtitleFileName
        self.subtitle2FileName = subtitle2FileName
        self.watched = watched
        self.folderID = folderID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        fileName = try container.decode(String.self, forKey: .fileName)
        dateAdded = try container.decode(Date.self, forKey: .dateAdded)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        fileSize = try container.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 0
        height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
        lastPosition = try container.decodeIfPresent(Double.self, forKey: .lastPosition) ?? 0
        subtitleFileName = try container.decodeIfPresent(String.self, forKey: .subtitleFileName)
        subtitle2FileName = try container.decodeIfPresent(String.self, forKey: .subtitle2FileName)
        watched = try container.decodeIfPresent(Bool.self, forKey: .watched) ?? false
        // Ontbreekt in v1-data: dan staat de video in de Library (root).
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
    }

    /// True als de titel alleen een UUID is (bv. "0D86297C-…-66C333C69E54"
    /// of met extensie "0D86297C-….mov"), zoals Foto's/Bestanden die soms
    /// als bestandsnaam meegeven. Zulke titels worden vervangen door een
    /// leesbare naam op basis van de importdatum.
    var hasUUIDTitle: Bool {
        Self.isUUIDTitle(title)
    }

    static func isUUIDTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if UUID(uuidString: trimmed) != nil { return true }
        let withoutExtension = (trimmed as NSString).deletingPathExtension
        return withoutExtension != trimmed && UUID(uuidString: withoutExtension) != nil
    }
}

// MARK: - Instellingen-keuzes

enum AppearanceMode: String, CaseIterable, Identifiable {
    case automatisch, dag, nacht
    var id: String { rawValue }
    var label: String {
        switch self {
        case .automatisch: return "Automatic"
        case .dag: return "Day"
        case .nacht: return "Night"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .automatisch: return nil
        case .dag: return .light
        case .nacht: return .dark
        }
    }
}

/// Afspeelmodus met exact de waarden Play Once / Loop / Playlist / Shuffle.
/// Raw values blijven de oude ("uit"/"een"/"alles") zodat een eventueel
/// bewaarde voorkeur netjes meemigreert: uit→Play Once, een→Loop,
/// alles→Playlist.
enum RepeatMode: String, CaseIterable, Identifiable {
    case playOnce = "uit"
    case loop = "een"
    case playlist = "alles"
    case shuffle
    var id: String { rawValue }
    var label: String {
        switch self {
        case .playOnce: return "Play Once"
        case .loop: return "Loop"
        case .playlist: return "Playlist"
        case .shuffle: return "Shuffle"
        }
    }
    var shortLabel: String { label }
    var detail: String {
        switch self {
        case .playOnce: return "Stopt na deze video"
        case .loop: return "Herhaalt dezelfde video"
        case .playlist: return "Speelt automatisch de volgende video, na de laatste weer vanaf het begin"
        case .shuffle: return "Speelt daarna een willekeurige video"
        }
    }
    var iconName: String {
        switch self {
        case .playOnce: return "play.circle"
        case .loop: return "repeat.1"
        case .playlist: return "list.bullet"
        case .shuffle: return "shuffle"
        }
    }
    var next: RepeatMode {
        switch self {
        case .playOnce: return .loop
        case .loop: return .playlist
        case .playlist: return .shuffle
        case .shuffle: return .playOnce
        }
    }
}

/// Spatial Audio met exact de waarden Off / Fixed / Head Tracked.
/// Raw values blijven de oude ("uit"/"aan"/"automatisch") voor migratie:
/// uit→Off, aan→Fixed, automatisch→Head Tracked.
enum SpatialAudioMode: String, CaseIterable, Identifiable {
    case off = "uit"
    case fixed = "aan"
    case headTracked = "automatisch"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .fixed: return "Fixed"
        case .headTracked: return "Head Tracked"
        }
    }
    var detail: String {
        switch self {
        case .off: return "Geen ruimtelijk geluid"
        case .fixed: return "Ruimtelijk geluid, vast"
        case .headTracked: return "Ruimtelijk geluid met head tracking"
        }
    }
}

enum SubtitleColorChoice: String, CaseIterable, Identifiable {
    case wit, geel, cyaan, groen, oranje, roze
    var id: String { rawValue }
    var label: String {
        switch self {
        case .wit: return "White"
        case .geel: return "Yellow"
        case .cyaan: return "Cyan"
        case .groen: return "Green"
        case .oranje: return "Orange"
        case .roze: return "Pink"
        }
    }
    var color: Color {
        switch self {
        case .wit: return .white
        case .geel: return .yellow
        case .cyaan: return .cyan
        case .groen: return .green
        case .oranje: return .orange
        case .roze: return .pink
        }
    }
}

enum SubtitlePositionChoice: String, CaseIterable, Identifiable {
    case laag, normaal, hoog
    var id: String { rawValue }
    var label: String {
        switch self {
        case .laag: return "Low"
        case .normaal: return "Normal"
        case .hoog: return "High"
        }
    }
    var bottomPadding: CGFloat {
        switch self {
        case .laag: return 18
        case .normaal: return 64
        case .hoog: return 130
        }
    }
}

/// Sorteervolgorde: Name / Date / Size / Duration, elk Ascending en
/// Descending. De raw values zijn nog die van v1 ("nieuwste", "titel", …)
/// zodat een bewaarde voorkeur blijft werken:
/// titel = Name Ascending, titelOmgekeerd = Name Descending,
/// oudste = Date Ascending, nieuwste = Date Descending,
/// grootteKleinste = Size Ascending, grootte = Size Descending,
/// duurKortste = Duration Ascending, duur = Duration Descending.
enum SortOrder: String, CaseIterable, Identifiable {
    case nieuwste, oudste, titel, titelOmgekeerd, duur, duurKortste, grootte, grootteKleinste
    var id: String { rawValue }

    /// Veld waarop gesorteerd wordt: "Name", "Date", "Size" of "Duration".
    var fieldLabel: String {
        switch self {
        case .titel, .titelOmgekeerd: return "Name"
        case .nieuwste, .oudste: return "Date"
        case .grootte, .grootteKleinste: return "Size"
        case .duur, .duurKortste: return "Duration"
        }
    }

    var isAscending: Bool {
        switch self {
        case .titel, .oudste, .grootteKleinste, .duurKortste: return true
        case .titelOmgekeerd, .nieuwste, .grootte, .duur: return false
        }
    }

    var directionLabel: String { isAscending ? "Ascending" : "Descending" }

    var label: String { "\(fieldLabel) · \(directionLabel)" }

    /// De vier sorteervelden in menuvolgorde, elk met Ascending/Descending.
    static let fieldOptions: [SortFieldOption] = [
        SortFieldOption(field: "Name", ascending: .titel, descending: .titelOmgekeerd),
        SortFieldOption(field: "Date", ascending: .oudste, descending: .nieuwste),
        SortFieldOption(field: "Size", ascending: .grootteKleinste, descending: .grootte),
        SortFieldOption(field: "Duration", ascending: .duurKortste, descending: .duur)
    ]
}

struct SortFieldOption: Identifiable {
    var field: String
    var ascending: SortOrder
    var descending: SortOrder
    var id: String { field }
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case blauw, paars, rood, groen, oranje, roze, cyaan, geel
    var id: String { rawValue }
    var label: String {
        switch self {
        case .blauw: return "Blue"
        case .paars: return "Purple"
        case .rood: return "Red"
        case .groen: return "Green"
        case .oranje: return "Orange"
        case .roze: return "Pink"
        case .cyaan: return "Cyan"
        case .geel: return "Yellow"
        }
    }
    var color: Color {
        switch self {
        case .blauw: return Color(red: 0.15, green: 0.45, blue: 1.0)
        case .paars: return Color(red: 0.55, green: 0.30, blue: 0.95)
        case .rood: return Color(red: 0.95, green: 0.25, blue: 0.30)
        case .groen: return Color(red: 0.15, green: 0.75, blue: 0.45)
        case .oranje: return Color(red: 1.0, green: 0.55, blue: 0.15)
        case .roze: return Color(red: 0.95, green: 0.35, blue: 0.65)
        case .cyaan: return Color(red: 0.10, green: 0.75, blue: 0.85)
        case .geel: return Color(red: 0.95, green: 0.75, blue: 0.10)
        }
    }
}

/// Voorkeurstalen voor audio- en ondertitelsporen ("" = automatisch).
/// Voorkeurstalen voor audio- en ondertitelsporen ("" = automatisch).
/// Alle populaire talen, doorzoekbaar in Instellingen → Languages.
enum LanguageChoice {
    static let options: [(code: String, label: String)] = [
        ("", "Automatic"),
        ("nl", "Nederlands"),
        ("en", "Engels"),
        ("fr", "Frans"),
        ("de", "Duits"),
        ("es", "Spaans"),
        ("pt", "Portugees"),
        ("it", "Italiaans"),
        ("ca", "Catalaans"),
        ("ar", "Arabisch"),
        ("fa", "Perzisch / Dari"),
        ("ps", "Pasjtoe"),
        ("tr", "Turks"),
        ("ur", "Urdu"),
        ("hi", "Hindi"),
        ("bn", "Bengaals"),
        ("pa", "Punjabi"),
        ("ta", "Tamil"),
        ("te", "Telugu"),
        ("mr", "Marathi"),
        ("gu", "Gujarati"),
        ("kn", "Kannada"),
        ("ml", "Malayalam"),
        ("ne", "Nepalees"),
        ("si", "Singalees"),
        ("ru", "Russisch"),
        ("uk", "Oekraïens"),
        ("be", "Wit-Russisch"),
        ("pl", "Pools"),
        ("cs", "Tsjechisch"),
        ("sk", "Slowaaks"),
        ("hu", "Hongaars"),
        ("ro", "Roemeens"),
        ("bg", "Bulgaars"),
        ("el", "Grieks"),
        ("hr", "Kroatisch"),
        ("sr", "Servisch"),
        ("bs", "Bosnisch"),
        ("sl", "Sloveens"),
        ("sq", "Albanees"),
        ("mk", "Macedonisch"),
        ("lt", "Litouws"),
        ("lv", "Lets"),
        ("et", "Estisch"),
        ("sv", "Zweeds"),
        ("da", "Deens"),
        ("no", "Noors"),
        ("fi", "Fins"),
        ("is", "IJslands"),
        ("zh-Hans", "Chinees (vereenvoudigd)"),
        ("zh-Hant", "Chinees (traditioneel)"),
        ("ja", "Japans"),
        ("ko", "Koreaans"),
        ("th", "Thais"),
        ("vi", "Vietnamees"),
        ("id", "Indonesisch"),
        ("ms", "Maleis"),
        ("tl", "Tagalog"),
        ("km", "Khmer"),
        ("lo", "Laotiaans"),
        ("my", "Birmaans"),
        ("mn", "Mongools"),
        ("he", "Hebreeuws"),
        ("ku", "Koerdisch"),
        ("az", "Azerbeidzjaans"),
        ("kk", "Kazachs"),
        ("uz", "Oezbeeks"),
        ("tg", "Tadzjieks"),
        ("ky", "Kirgizisch"),
        ("tk", "Turkmeens"),
        ("ka", "Georgisch"),
        ("hy", "Armeens"),
        ("sw", "Swahili"),
        ("am", "Amhaars"),
        ("so", "Somalisch"),
        ("af", "Afrikaans")
    ]

    static func label(for code: String) -> String {
        options.first { $0.code == code }?.label ?? "Automatic"
    }
}

// MARK: - App-instellingen (persistent via UserDefaults)

final class AppSettings: ObservableObject {
    @Published var appearance: AppearanceMode { didSet { save() } }
    @Published var accent: AccentChoice { didSet { save() } }
    @Published var defaultSpeed: Double { didSet { save() } }
    @Published var repeatMode: RepeatMode { didSet { save() } }
    @Published var resumeEnabled: Bool { didSet { save() } }
    @Published var autoPiP: Bool { didSet { save() } }
    @Published var subtitlesEnabled: Bool { didSet { save() } }
    @Published var sortOrder: SortOrder { didSet { save() } }
    @Published var gridMode: Bool { didSet { save() } }

    // Afspelen (screenshot-opties)
    @Published var preferredAudioLanguage: String { didSet { save() } }
    @Published var preferredSubtitleLanguage: String { didSet { save() } }
    @Published var continueInBackground: Bool { didSet { save() } }
    @Published var hdrPlayback: Bool { didSet { save() } }
    @Published var spatialAudio: SpatialAudioMode { didSet { save() } }
    @Published var enhancedQuality: Bool { didSet { save() } }
    @Published var audioBoost: Double { didSet { save() } }
    @Published var skipInterval: Double { didSet { save() } }

    // Interface
    @Published var haptics: Bool { didSet { save() } }
    @Published var matchVideoOrientation: Bool { didSet { save() } }
    // Gebaren (exact zoals Gestures-screenshot; Show/Hide Controls en
    // Change Zoom Level hebben geen toggle en staan altijd aan)
    @Published var gestureTwoFingerPlayPause: Bool { didSet { save() } }
    @Published var gestureCenterPlayPause: Bool { didSet { save() } }
    @Published var gestureSeekSwipe: Bool { didSet { save() } }
    @Published var gestureDoubleTapSkip: Bool { didSet { save() } }
    @Published var gestureScreenshotSwipe: Bool { didSet { save() } }
    @Published var gestureLongPressSpeed: Bool { didSet { save() } }
    @Published var gestureVolumeEdge: Bool { didSet { save() } }
    @Published var gestureBrightnessEdge: Bool { didSet { save() } }

    // Ondertitels
    @Published var subtitleFontSize: Double { didSet { save() } }
    @Published var subtitleColor: SubtitleColorChoice { didSet { save() } }
    @Published var subtitleBackground: Bool { didSet { save() } }
    @Published var subtitlePosition: SubtitlePositionChoice { didSet { save() } }
    @Published var dualSubtitles: Bool { didSet { save() } }

    private let defaults = UserDefaults.standard
    private var loading = true

    init() {
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .automatisch
        accent = AccentChoice(rawValue: defaults.string(forKey: "accent") ?? "") ?? .blauw
        let speed = defaults.double(forKey: "defaultSpeed")
        defaultSpeed = speed > 0 ? min(max(speed, 0.1), 4.0) : 1.0
        repeatMode = RepeatMode(rawValue: defaults.string(forKey: "repeatMode") ?? "") ?? .playlist
        resumeEnabled = defaults.object(forKey: "resumeEnabled") as? Bool ?? true
        autoPiP = defaults.object(forKey: "autoPiP") as? Bool ?? true
        subtitlesEnabled = defaults.object(forKey: "subtitlesEnabled") as? Bool ?? true
        sortOrder = SortOrder(rawValue: defaults.string(forKey: "sortOrder") ?? "") ?? .nieuwste
        gridMode = defaults.object(forKey: "gridMode") as? Bool ?? true

        preferredAudioLanguage = defaults.string(forKey: "preferredAudioLanguage") ?? ""
        preferredSubtitleLanguage = defaults.string(forKey: "preferredSubtitleLanguage") ?? ""
        continueInBackground = defaults.object(forKey: "continueInBackground") as? Bool ?? true
        hdrPlayback = defaults.object(forKey: "hdrPlayback") as? Bool ?? true
        spatialAudio = SpatialAudioMode(rawValue: defaults.string(forKey: "spatialAudio") ?? "") ?? .headTracked
        enhancedQuality = defaults.object(forKey: "enhancedQuality") as? Bool ?? true
        let boost = defaults.double(forKey: "audioBoost")
        audioBoost = boost >= 1 ? min(boost, 2.0) : 1.0
        let skip = defaults.double(forKey: "skipInterval")
        skipInterval = skip > 0 ? skip : 10

        haptics = defaults.object(forKey: "haptics") as? Bool ?? true
        matchVideoOrientation = defaults.object(forKey: "matchVideoOrientation") as? Bool ?? true
        gestureTwoFingerPlayPause = defaults.object(forKey: "gestureTwoFingerPlayPause") as? Bool ?? true
        gestureCenterPlayPause = defaults.object(forKey: "gestureCenterPlayPause") as? Bool ?? true
        gestureSeekSwipe = defaults.object(forKey: "gestureSeekSwipe") as? Bool ?? true
        gestureDoubleTapSkip = defaults.object(forKey: "gestureDoubleTapSkip") as? Bool ?? true
        // Standaard UIT, zoals in de Gestures-screenshot:
        gestureScreenshotSwipe = defaults.object(forKey: "gestureScreenshotSwipe") as? Bool ?? false
        gestureLongPressSpeed = defaults.object(forKey: "gestureLongPressSpeed") as? Bool ?? false
        // Volume/Brightness waren eerst één gecombineerde toggle; migreer die.
        let legacyEdge = defaults.object(forKey: "gestureVerticalVolumeBrightness") as? Bool ?? true
        gestureVolumeEdge = defaults.object(forKey: "gestureVolumeEdge") as? Bool ?? legacyEdge
        gestureBrightnessEdge = defaults.object(forKey: "gestureBrightnessEdge") as? Bool ?? legacyEdge

        let fontSize = defaults.double(forKey: "subtitleFontSize")
        subtitleFontSize = fontSize > 0 ? min(max(fontSize, 13), 30) : 17
        subtitleColor = SubtitleColorChoice(rawValue: defaults.string(forKey: "subtitleColor") ?? "") ?? .wit
        subtitleBackground = defaults.object(forKey: "subtitleBackground") as? Bool ?? true
        subtitlePosition = SubtitlePositionChoice(rawValue: defaults.string(forKey: "subtitlePosition") ?? "") ?? .normaal
        dualSubtitles = defaults.object(forKey: "dualSubtitles") as? Bool ?? false
        loading = false
    }

    private func save() {
        guard !loading else { return }
        defaults.set(appearance.rawValue, forKey: "appearance")
        defaults.set(accent.rawValue, forKey: "accent")
        defaults.set(defaultSpeed, forKey: "defaultSpeed")
        defaults.set(repeatMode.rawValue, forKey: "repeatMode")
        defaults.set(resumeEnabled, forKey: "resumeEnabled")
        defaults.set(autoPiP, forKey: "autoPiP")
        defaults.set(subtitlesEnabled, forKey: "subtitlesEnabled")
        defaults.set(sortOrder.rawValue, forKey: "sortOrder")
        defaults.set(gridMode, forKey: "gridMode")
        defaults.set(preferredAudioLanguage, forKey: "preferredAudioLanguage")
        defaults.set(preferredSubtitleLanguage, forKey: "preferredSubtitleLanguage")
        defaults.set(continueInBackground, forKey: "continueInBackground")
        defaults.set(hdrPlayback, forKey: "hdrPlayback")
        defaults.set(spatialAudio.rawValue, forKey: "spatialAudio")
        defaults.set(enhancedQuality, forKey: "enhancedQuality")
        defaults.set(audioBoost, forKey: "audioBoost")
        defaults.set(skipInterval, forKey: "skipInterval")
        defaults.set(haptics, forKey: "haptics")
        defaults.set(matchVideoOrientation, forKey: "matchVideoOrientation")
        defaults.set(gestureTwoFingerPlayPause, forKey: "gestureTwoFingerPlayPause")
        defaults.set(gestureCenterPlayPause, forKey: "gestureCenterPlayPause")
        defaults.set(gestureSeekSwipe, forKey: "gestureSeekSwipe")
        defaults.set(gestureDoubleTapSkip, forKey: "gestureDoubleTapSkip")
        defaults.set(gestureScreenshotSwipe, forKey: "gestureScreenshotSwipe")
        defaults.set(gestureLongPressSpeed, forKey: "gestureLongPressSpeed")
        defaults.set(gestureVolumeEdge, forKey: "gestureVolumeEdge")
        defaults.set(gestureBrightnessEdge, forKey: "gestureBrightnessEdge")
        defaults.set(subtitleFontSize, forKey: "subtitleFontSize")
        defaults.set(subtitleColor.rawValue, forKey: "subtitleColor")
        defaults.set(subtitleBackground, forKey: "subtitleBackground")
        defaults.set(subtitlePosition.rawValue, forKey: "subtitlePosition")
        defaults.set(dualSubtitles, forKey: "dualSubtitles")
    }
}

// MARK: - Formattering (Nederlands)

enum Format {
    static func fileSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 1 {
            return String(format: "%.1f GB", gb).replacingOccurrences(of: ".", with: ",")
        }
        let mb = Double(bytes) / 1_000_000.0
        if mb >= 1 {
            return String(format: "%.1f MB", mb).replacingOccurrences(of: ".", with: ",")
        }
        let kb = Double(bytes) / 1_000.0
        if kb >= 1 {
            return "\(Int(kb.rounded())) KB"
        }
        return "1 KB"
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nl_NL")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Datum + tijd, bv. "1 jan 2027 19:38" (voor leesbare videotitels).
    static func dateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "nl_NL")
        formatter.dateFormat = "d MMM yyyy HH:mm"
        return formatter.string(from: date)
    }

    static func speed(_ value: Double) -> String {
        if value == value.rounded() {
            return "\(Int(value))×"
        }
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text.replacingOccurrences(of: ".", with: ",") + "×"
    }
}

// MARK: - Trillingen

enum Haptics {
    static func tap(enabled: Bool) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func success(enabled: Bool) {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

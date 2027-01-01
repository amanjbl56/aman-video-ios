import Foundation
import Combine
import AVFoundation
import AVKit
import MediaPlayer
import UIKit

// Afspeelklok apart van de engine, zodat alleen de bediening opnieuw
// tekent bij elke tik (vloeiend 60 fps, geen drift in de hoofdview).
final class PlayerClock: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
}

/// Eén kiesbaar audio- of ondertitelspoor uit het bestand.
struct TrackOption: Identifiable {
    var id: Int
    var name: String
    var detail: String
    var option: AVMediaSelectionOption?
}

@MainActor
final class PlayerEngine: NSObject, ObservableObject {
    let player = AVPlayer()
    let clock = PlayerClock()

    @Published private(set) var currentItem: VideoItem?
    @Published private(set) var displayTitle: String = ""
    @Published private(set) var isRemote = false
    @Published private(set) var isPlaying = false
    @Published var rate: Double = 1.0
    @Published var repeatMode: RepeatMode = .playlist
    @Published private(set) var srtSubtitle: String?
    @Published private(set) var srt2Subtitle: String?
    @Published private(set) var embeddedSubtitle: String?
    @Published private(set) var hasSubtitles = false
    @Published private(set) var hasSubtitles2 = false
    @Published var subtitlesOn = true

    // Sporen (screenshot 6)
    @Published private(set) var videoInfoText: String = ""
    @Published private(set) var audioOptions: [TrackOption] = []
    @Published private(set) var subtitleOptions: [TrackOption] = []
    @Published private(set) var selectedAudioIndex: Int = 0   // -1 = uit (gedempt)
    @Published private(set) var selectedSubtitleIndex: Int = -1 // -1 = uit

    // Callbacks naar de bibliotheek (positie bewaren, URL's opzoeken).
    var onPositionUpdate: ((UUID, Double) -> Void)?
    var urlProvider: ((VideoItem) -> URL)?
    var subtitleURLProvider: ((VideoItem) -> URL?)?
    var subtitle2URLProvider: ((VideoItem) -> URL?)?

    private var playlist: [VideoItem] = []
    private var currentIndex: Int = 0
    private var cues: [SubtitleCue] = []
    private var cues2: [SubtitleCue] = []
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var pipController: AVPictureInPictureController?
    private weak var playerLayer: AVPlayerLayer?
    private var lastSavedPosition: Double = -10
    private var pendingSeek: Double?
    private var currentAsset: AVURLAsset?
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?

    // Instellingen-snapshot
    private var resumeEnabled = true
    private var autoPiP = true
    private var continueInBackground = true
    private var hdrPlayback = true
    private var enhancedQuality = true
    private var spatialAudio: SpatialAudioMode = .headTracked
    private var audioBoost: Double = 1.0
    private var preferredAudioLanguage = ""
    private var preferredSubtitleLanguage = ""

    var hasNext: Bool { currentIndex + 1 < playlist.count }
    var hasPrevious: Bool { currentIndex > 0 }
    var isPiPSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    var isPiPActive: Bool { pipController?.isPictureInPictureActive ?? false }

    override init() {
        super.init()
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        player.automaticallyWaitsToMinimizeStalling = true
        configureAudioSession()
        addTimeObserver()
        setupRemoteCommands()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification,
            object: nil
        )
    }

    @objc private func appDidEnterBackground() {
        // "Continue in Background" uit = pauzeren, behalve tijdens PiP.
        if !continueInBackground, !isPiPActive {
            pause()
        }
    }

    // MARK: - Configuratie

    func configure(settings: AppSettings) {
        rate = settings.defaultSpeed
        repeatMode = settings.repeatMode
        resumeEnabled = settings.resumeEnabled
        autoPiP = settings.autoPiP
        subtitlesOn = settings.subtitlesEnabled
        continueInBackground = settings.continueInBackground
        hdrPlayback = settings.hdrPlayback
        enhancedQuality = settings.enhancedQuality
        spatialAudio = settings.spatialAudio
        audioBoost = settings.audioBoost
        preferredAudioLanguage = settings.preferredAudioLanguage
        preferredSubtitleLanguage = settings.preferredSubtitleLanguage
        pipController?.canStartPictureInPictureAutomaticallyFromInline = autoPiP
        applyLayerSettings()
        applySpatialAudio()
        Task { await applyAudioBoost() }
    }

    /// Live bijwerken vanuit het afspeel-paneel.
    func updatePlaybackOptions(spatialAudio: SpatialAudioMode, boost: Double,
                               enhancedQuality: Bool, hdr: Bool) {
        self.spatialAudio = spatialAudio
        self.audioBoost = boost
        self.enhancedQuality = enhancedQuality
        self.hdrPlayback = hdr
        applyLayerSettings()
        applySpatialAudio()
        Task { await applyAudioBoost() }
    }

    private func applyLayerSettings() {
        guard let layer = playerLayer else { return }
        // Verbeterde kwaliteit: echte scaling-filters op de player layer.
        if enhancedQuality {
            layer.magnificationFilter = .trilinear
            layer.minificationFilter = .trilinear
            layer.minificationFilterBias = 0
        } else {
            layer.magnificationFilter = .linear
            layer.minificationFilter = .linear
        }
        // HDR: extended dynamic range op de layer aan/uit.
        layer.wantsExtendedDynamicRangeContent = hdrPlayback
    }

    private func applySpatialAudio() {
        guard let item = player.currentItem else { return }
        switch spatialAudio {
        case .off:
            item.allowedAudioSpatializationFormats = []
        case .fixed, .headTracked:
            // Fixed én Head Tracked: spatialiseer mono/stereo en
            // meerkanaals audio. Eerlijk: of head tracking echt volgt,
            // bepaalt iOS samen met de koptelefoon (bv. AirPods) en de
            // Spatial Audio-instelling in het Bedieningspaneel; de app
            // zet alleen de spatialisatie aan en belooft niet meer.
            item.allowedAudioSpatializationFormats = [.monoStereoAndMultichannel]
        }
    }

    private func applyAudioBoost() async {
        guard let item = player.currentItem, let asset = currentAsset else { return }
        if audioBoost <= 1.0 {
            item.audioMix = nil
            return
        }
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              !tracks.isEmpty else { return }
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map { track in
            let parameters = AVMutableAudioMixInputParameters(track: track)
            parameters.setVolume(Float(min(audioBoost, 2.0)), at: .zero)
            return parameters
        }
        item.audioMix = mix
    }

    // MARK: - Starten / stoppen

    func start(item: VideoItem, playlist: [VideoItem]) {
        savePosition()
        isRemote = false
        self.playlist = playlist.isEmpty ? [item] : playlist
        currentIndex = self.playlist.firstIndex(where: { $0.id == item.id }) ?? 0
        loadCurrent(autoplay: true)
    }

    /// Stream een video direct van een URL (niet in de bibliotheek).
    func startRemote(url: URL, title: String) {
        savePosition()
        isRemote = true
        playlist = []
        currentIndex = 0
        currentItem = nil
        displayTitle = title
        loadAsset(url: url, resumePosition: nil, durationHint: 0, autoplay: true)
        cues = []
        cues2 = []
        hasSubtitles = false
        hasSubtitles2 = false
    }

    func stop() {
        savePosition()
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    private func loadCurrent(autoplay: Bool) {
        guard playlist.indices.contains(currentIndex) else { return }
        let item = playlist[currentIndex]
        currentItem = item
        displayTitle = item.title
        guard let url = urlProvider?(item) else { return }

        // Ondertitels (.srt) laden als ze gekoppeld zijn.
        if let subtitleURL = subtitleURLProvider?(item) {
            cues = SRTParser.parseFile(at: subtitleURL)
        } else {
            cues = []
        }
        if let subtitle2URL = subtitle2URLProvider?(item) {
            cues2 = SRTParser.parseFile(at: subtitle2URL)
        } else {
            cues2 = []
        }
        hasSubtitles = !cues.isEmpty
        hasSubtitles2 = !cues2.isEmpty

        let resume = (resumeEnabled && item.isStarted) ? item.lastPosition : nil
        loadAsset(url: url, resumePosition: resume, durationHint: item.duration, autoplay: autoplay)
    }

    private func loadAsset(url: URL, resumePosition: Double?, durationHint: Double, autoplay: Bool) {
        let asset = AVURLAsset(url: url)
        currentAsset = asset
        let playerItem = AVPlayerItem(asset: asset)

        // Ingebedde ondertitels zelf renderen (styling + dubbele ondertitels).
        let legibleOutput = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
        legibleOutput.suppressesPlayerRendering = true
        legibleOutput.setDelegate(self, queue: .main)
        playerItem.add(legibleOutput)

        player.replaceCurrentItem(with: playerItem)
        player.isMuted = false
        selectedAudioIndex = 0
        selectedSubtitleIndex = -1
        embeddedSubtitle = nil
        srtSubtitle = nil
        srt2Subtitle = nil
        clock.duration = durationHint
        clock.currentTime = resumePosition ?? 0
        lastSavedPosition = -10
        pendingSeek = resumePosition

        observeEnd(of: playerItem)
        observeStatus(of: playerItem)
        applySpatialAudio()
        Task { await applyAudioBoost() }
        Task { await loadTrackInfo(asset: asset, item: playerItem) }

        if autoplay {
            play()
        } else {
            isPlaying = false
            updateNowPlaying()
        }
    }

    // MARK: - Sporen laden en kiezen

    private func loadTrackInfo(asset: AVURLAsset, item: AVPlayerItem) async {
        // Video-info: resolutie + codec.
        if let track = try? await asset.loadTracks(withMediaType: .video).first {
            let size = (try? await track.load(.naturalSize)) ?? .zero
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let transformed = size.applying(transform)
            let width = Int(abs(transformed.width).rounded())
            let height = Int(abs(transformed.height).rounded())
            var codec = ""
            if let descriptions = try? await track.load(.formatDescriptions),
               let first = descriptions.first {
                codec = Self.codecName(for: CMFormatDescriptionGetMediaSubType(first))
            }
            if width > 0, height > 0 {
                videoInfoText = codec.isEmpty ? "\(width) × \(height)" : "\(width) × \(height) · \(codec)"
            }
        }

        // Audio-sporen.
        audioGroup = try? await asset.loadMediaSelectionGroup(for: .audible)
        if let group = audioGroup {
            audioOptions = group.options.enumerated().map { index, option in
                TrackOption(id: index,
                            name: Self.optionName(option),
                            detail: Self.optionDetail(option),
                            option: option)
            }
            // Voorkeurstaal automatisch kiezen.
            if let preferred = preferredOption(in: group, language: preferredAudioLanguage) {
                item.select(preferred, in: group)
                selectedAudioIndex = group.options.firstIndex(of: preferred) ?? 0
            } else if let selected = item.currentMediaSelection.selectedMediaOption(in: group) {
                selectedAudioIndex = group.options.firstIndex(of: selected) ?? 0
            }
        } else {
            audioOptions = []
        }

        // Ingebedde ondertitelsporen.
        subtitleGroup = try? await asset.loadMediaSelectionGroup(for: .legible)
        if let group = subtitleGroup {
            subtitleOptions = group.options.enumerated().map { index, option in
                TrackOption(id: index,
                            name: Self.optionName(option),
                            detail: Self.optionDetail(option),
                            option: option)
            }
            if subtitlesOn,
               let preferred = preferredOption(in: group, language: preferredSubtitleLanguage) {
                item.select(preferred, in: group)
                selectedSubtitleIndex = group.options.firstIndex(of: preferred) ?? -1
            } else {
                item.select(nil, in: group)
                selectedSubtitleIndex = -1
            }
        } else {
            subtitleOptions = []
        }
    }

    private func preferredOption(in group: AVMediaSelectionGroup, language: String) -> AVMediaSelectionOption? {
        guard !language.isEmpty else { return nil }
        let wanted = language.lowercased()
        // Aliassen die in bestanden voorkomen (bv. fil voor Tagalog).
        let aliases: [String: [String]] = [
            "tl": ["fil"], "he": ["iw"], "no": ["nb", "nn"], "pa": ["pan"]
        ]
        let wantedCodes = [wanted] + (aliases[wanted] ?? [])
        return group.options.first { option in
            let tag = (option.extendedLanguageTag ?? "").lowercased()
            let code = option.locale?.language.languageCode?.identifier.lowercased() ?? ""
            let script = option.locale?.language.script?.identifier.lowercased() ?? ""
            let codeWithScript = script.isEmpty ? code : "\(code)-\(script)"
            return wantedCodes.contains { candidate in
                if candidate.contains("-") {
                    // bv. zh-hans: alleen hetzelfde schrift kiezen.
                    return tag == candidate
                        || tag.hasPrefix(candidate + "-")
                        || codeWithScript == candidate
                }
                return code == candidate
                    || tag == candidate
                    || tag.hasPrefix(candidate + "-")
            }
        }
    }

    func selectAudio(index: Int) {
        guard let item = player.currentItem else { return }
        if index < 0 {
            player.isMuted = true
            selectedAudioIndex = -1
            return
        }
        player.isMuted = false
        if let group = audioGroup, group.options.indices.contains(index) {
            item.select(group.options[index], in: group)
        }
        selectedAudioIndex = index
    }

    func selectSubtitle(index: Int) {
        guard let item = player.currentItem else { return }
        if let group = subtitleGroup {
            if index >= 0, group.options.indices.contains(index) {
                item.select(group.options[index], in: group)
            } else {
                item.select(nil, in: group)
            }
        }
        selectedSubtitleIndex = index
        if index < 0 {
            embeddedSubtitle = nil
        }
    }

    nonisolated private static func optionName(_ option: AVMediaSelectionOption) -> String {
        if let locale = option.locale,
           let language = locale.language.languageCode?.identifier {
            let name = Locale(identifier: "nl_NL").localizedString(forLanguageCode: language)
            if let name = name, !name.isEmpty {
                return name.prefix(1).uppercased() + name.dropFirst()
            }
        }
        return option.displayName
    }

    nonisolated private static func optionDetail(_ option: AVMediaSelectionOption) -> String {
        var parts: [String] = []
        if let subtype = option.mediaSubTypes.first {
            parts.append(codecName(for: subtype.uint32Value))
        }
        if option.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility) {
            parts.append("beschrijvend")
        }
        if option.hasMediaCharacteristic(.transcribesSpokenDialogForAccessibility) {
            parts.append("SDH")
        }
        return parts.joined(separator: " · ")
    }

    nonisolated static func codecName(for fourCC: FourCharCode) -> String {
        let chars: [UInt8] = [
            UInt8((fourCC >> 24) & 0xFF), UInt8((fourCC >> 16) & 0xFF),
            UInt8((fourCC >> 8) & 0xFF), UInt8(fourCC & 0xFF)
        ]
        let code = String(bytes: chars, encoding: .ascii) ?? ""
        switch code {
        case "avc1", "avc3": return "H264"
        case "hvc1", "hev1", "dvh1": return "HEVC"
        case "mp4a": return "AAC"
        case "ac-3": return "Dolby Digital"
        case "ec-3": return "Dolby Digital Plus"
        case "alac": return "ALAC"
        case "mp4v": return "MPEG-4"
        case "tx3g", "text", "sbtl": return "Tekst"
        case "wvtt": return "WebVTT"
        default: return code.uppercased()
        }
    }

    // MARK: - Bediening

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        configureAudioSession()
        player.play()
        player.rate = Float(rate)
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        let clamped = min(max(seconds, 0), max(clock.duration, 0))
        clock.currentTime = clamped
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.updateSubtitles(at: clamped)
                self?.savePosition()
                self?.updateNowPlaying()
            }
        }
    }

    func skip(by delta: Double) {
        seek(to: clock.currentTime + delta)
    }

    func setRate(_ newRate: Double) {
        rate = min(max(newRate, 0.1), 4.0)
        if isPlaying {
            player.rate = Float(rate)
        }
        updateNowPlaying()
    }

    func next() {
        if repeatMode == .shuffle, playlist.count > 1 {
            savePosition()
            var candidate = currentIndex
            while candidate == currentIndex {
                candidate = Int.random(in: 0..<playlist.count)
            }
            currentIndex = candidate
            loadCurrent(autoplay: true)
            return
        }
        if hasNext {
            savePosition()
            currentIndex += 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .playlist, playlist.count > 1 {
            // Playlist: na de laatste weer vanaf het begin.
            savePosition()
            currentIndex = 0
            loadCurrent(autoplay: true)
        }
    }

    func previous() {
        if clock.currentTime > 3 {
            seek(to: 0)
            return
        }
        if hasPrevious {
            savePosition()
            currentIndex -= 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .playlist, playlist.count > 1 {
            savePosition()
            currentIndex = playlist.count - 1
            loadCurrent(autoplay: true)
        } else {
            seek(to: 0)
        }
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    // MARK: - Screenshot (native resolutie)

    func captureFrame() async -> UIImage? {
        guard let asset = currentAsset else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .zero // native resolutie, volledige kwaliteit
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let time = player.currentTime()
        do {
            let (image, _) = try await generator.image(at: time)
            return UIImage(cgImage: image)
        } catch {
            return nil
        }
    }

    // MARK: - Picture-in-Picture

    func attach(playerLayer: AVPlayerLayer) {
        self.playerLayer = playerLayer
        applyLayerSettings()
        guard isPiPSupported else { return }
        if pipController == nil {
            pipController = AVPictureInPictureController(playerLayer: playerLayer)
            pipController?.delegate = self
        }
        pipController?.canStartPictureInPictureAutomaticallyFromInline = autoPiP
    }

    func togglePiP() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive {
            pip.stopPictureInPicture()
        } else {
            pip.startPictureInPicture()
        }
    }

    // MARK: - Positie bewaren

    private func savePosition() {
        guard let item = currentItem else { return }
        onPositionUpdate?(item.id, clock.currentTime)
        lastSavedPosition = clock.currentTime
    }

    // MARK: - Observers

    private func addTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self = self else { return }
            Task { @MainActor in
                let seconds = CMTimeGetSeconds(time)
                guard seconds.isFinite else { return }
                self.clock.currentTime = seconds
                if let itemDuration = self.player.currentItem?.duration {
                    let total = CMTimeGetSeconds(itemDuration)
                    if total.isFinite, total > 0 {
                        self.clock.duration = total
                    }
                }
                self.updateSubtitles(at: seconds)
                if self.isPlaying, abs(seconds - self.lastSavedPosition) >= 5 {
                    self.savePosition()
                }
            }
        }
    }

    private func observeEnd(of playerItem: AVPlayerItem) {
        if let endObserver = endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handlePlaybackEnded()
            }
        }
    }

    private func observeStatus(of playerItem: AVPlayerItem) {
        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            if item.status == .readyToPlay {
                Task { @MainActor in
                    guard let self = self else { return }
                    if let target = self.pendingSeek {
                        self.pendingSeek = nil
                        self.player.seek(
                            to: CMTime(seconds: target, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero
                        )
                    }
                    self.updateNowPlaying()
                }
            }
        }
    }

    private func handlePlaybackEnded() {
        if let item = currentItem {
            onPositionUpdate?(item.id, clock.duration) // markeert als bekeken
        }

        switch repeatMode {
        case .playOnce:
            // Play Once: stoppen na deze video, niet naar de volgende.
            isPlaying = false
            clock.currentTime = 0
            player.pause()
            player.seek(to: .zero)
            updateNowPlaying()
        case .loop:
            // Loop: dezelfde video herhalen.
            seek(to: 0)
            play()
        case .playlist:
            // Playlist: automatisch de volgende, na de laatste weer
            // vanaf het begin.
            if playlist.isEmpty {
                seek(to: 0)
                play()
            } else {
                currentIndex = hasNext ? currentIndex + 1 : 0
                loadCurrent(autoplay: true)
            }
        case .shuffle:
            if playlist.count > 1 {
                next()
            } else {
                seek(to: 0)
                play()
            }
        }
    }

    private func updateSubtitles(at seconds: Double) {
        guard subtitlesOn else {
            if srtSubtitle != nil { srtSubtitle = nil }
            if srt2Subtitle != nil { srt2Subtitle = nil }
            return
        }
        let first = cues.isEmpty ? nil : SRTParser.cue(at: seconds, in: cues)
        if first != srtSubtitle { srtSubtitle = first }
        let second = cues2.isEmpty ? nil : SRTParser.cue(at: seconds, in: cues2)
        if second != srt2Subtitle { srt2Subtitle = second }
    }

    func refreshSubtitles() {
        updateSubtitles(at: clock.currentTime)
        if !subtitlesOn {
            embeddedSubtitle = nil
        }
    }

    /// Na het koppelen van een .srt in de speler: opnieuw laden.
    func reloadSubtitles() {
        guard let item = currentItem else { return }
        if let subtitleURL = subtitleURLProvider?(item) {
            cues = SRTParser.parseFile(at: subtitleURL)
        }
        if let subtitle2URL = subtitle2URLProvider?(item) {
            cues2 = SRTParser.parseFile(at: subtitle2URL)
        }
        hasSubtitles = !cues.isEmpty
        hasSubtitles2 = !cues2.isEmpty
        refreshSubtitles()
    }

    // MARK: - Audio / achtergrond

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    // MARK: - Now Playing + vergrendelscherm-bediening

    private func updateNowPlaying() {
        guard !displayTitle.isEmpty else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: displayTitle,
            MPMediaItemPropertyPlaybackDuration: clock.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue
        ]
        info[MPMediaItemPropertyArtist] = "Aman Video Player"
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [10]
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: 10) }
            return .success
        }
        center.skipBackwardCommand.preferredIntervals = [10]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skip(by: -10) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = positionEvent.positionTime
            Task { @MainActor in self?.seek(to: target) }
            return .success
        }
    }
}

// MARK: - PiP-delegate

extension PlayerEngine: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

// MARK: - Ingebedde ondertitels

extension PlayerEngine: AVPlayerItemLegibleOutputPushDelegate {
    nonisolated func legibleOutput(
        _ output: AVPlayerItemLegibleOutput,
        didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers: [Any],
        forItemTime itemTime: CMTime
    ) {
        let text = strings.map { $0.string }.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        Task { @MainActor in
            self.embeddedSubtitle = (self.subtitlesOn && !text.isEmpty) ? text : nil
        }
    }
}

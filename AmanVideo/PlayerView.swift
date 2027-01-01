import SwiftUI
import UIKit
import AVFoundation
import AVKit
import MediaPlayer
import Photos

// MARK: - AVPlayerLayer als SwiftUI-view

final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerSurface: UIViewRepresentable {
    var player: AVPlayer
    var fillMode: Bool
    var onLayerReady: (AVPlayerLayer) -> Void

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fillMode ? .resizeAspectFill : .resizeAspect
        DispatchQueue.main.async {
            onLayerReady(view.playerLayer)
        }
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        let gravity: AVLayerVideoGravity = fillMode ? .resizeAspectFill : .resizeAspect
        if uiView.playerLayer.videoGravity != gravity {
            uiView.playerLayer.videoGravity = gravity
        }
    }
}

// Systeemvolume instellen via een verborgen MPVolumeView (standaardtechniek).
struct SystemVolumeView: UIViewRepresentable {
    static var slider: UISlider?

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.alpha = 0.01
        DispatchQueue.main.async {
            SystemVolumeView.slider = view.subviews.compactMap { $0 as? UISlider }.first
        }
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}

    static func setVolume(_ value: Float) {
        DispatchQueue.main.async {
            slider?.value = min(max(value, 0), 1)
        }
    }

    static var currentVolume: Float {
        AVAudioSession.sharedInstance().outputVolume
    }
}

struct ScreenshotShareItem: Identifiable {
    var id = UUID()
    var image: UIImage
}

// MARK: - Speler-scherm

struct PlayerView: View {
    @ObservedObject var engine: PlayerEngine
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var cast: CastController
    @Environment(\.dismiss) private var dismiss

    @State private var showCastSheet = false
    @State private var showPlaybackPanel = false
    @State private var showTracksPanel = false
    @State private var controlsVisible = true
    @State private var hideTask: Task<Void, Never>?
    @State private var indicatorText: String?
    @State private var indicatorIcon: String?
    @State private var shareItem: ShareItem?
    @State private var screenshotShare: ScreenshotShareItem?
    @State private var fillMode = false
    @State private var subtitleImportSecond: Bool?

    // Gebaren-state
    @State private var dragStart: CGPoint?
    @State private var dragStartTime: Date?
    @State private var lastDragY: CGFloat = 0
    @State private var verticalAdjusted = false
    @State private var lastTapTime: Date?
    @State private var lastTapSideLeft = false
    @State private var singleTapTask: Task<Void, Never>?
    @State private var longPressTask: Task<Void, Never>?
    @State private var isLongPressing = false
    @State private var rateBeforeLongPress: Double = 1.0
    @State private var gestureVolume: Float = 0.5
    @State private var gestureBrightness: CGFloat = 0.5
    @State private var verticalIsBrightness = false
    @State private var dragDirectionLocked = false
    @State private var seekAdjusted = false
    @State private var seekStartValue: Double = 0
    @State private var seekTarget: Double = 0
    @State private var suppressTapUntil: Date?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()

                PlayerSurface(player: engine.player, fillMode: fillMode) { layer in
                    engine.attach(playerLayer: layer)
                }
                .ignoresSafeArea()

                gestureLayer(size: geometry.size)
                    .ignoresSafeArea()

                // Multi-touch gebaren (2-vinger tik, 3-vinger veeg)
                // via UIKit-recognizers op het venster.
                MultiTouchGestures(
                    twoFingerTapEnabled: settings.gestureTwoFingerPlayPause,
                    screenshotSwipeEnabled: settings.gestureScreenshotSwipe,
                    onTwoFingerTap: { handleTwoFingerTap() },
                    onScreenshotSwipe: { handleScreenshotSwipe() }
                )
                .allowsHitTesting(false)

                subtitleOverlay

                if let indicatorText = indicatorText {
                    HStack(spacing: 8) {
                        if let indicatorIcon = indicatorIcon {
                            Image(systemName: indicatorIcon)
                        }
                        Text(indicatorText)
                    }
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
                }

                if controlsVisible {
                    controlsOverlay
                        .transition(.opacity)
                }

                if showPlaybackPanel {
                    panelContainer {
                        playbackPanel
                    }
                }
                if showTracksPanel {
                    panelContainer {
                        tracksPanel
                    }
                }
            }
        }
        .background(SystemVolumeView().frame(width: 1, height: 1).opacity(0.01))
        .statusBarHidden(!controlsVisible)
        .sheet(item: $shareItem) { item in
            ShareSheet(items: [item.url])
        }
        .sheet(item: $screenshotShare) { item in
            ShareSheet(items: [item.image])
        }
        .sheet(isPresented: $showCastSheet) {
            if let item = engine.currentItem {
                CastSheetView(item: item)
            }
        }
        .sheet(item: Binding<SubtitleImportTarget?>(
            get: { subtitleImportSecond.map { SubtitleImportTarget(second: $0) } },
            set: { subtitleImportSecond = $0?.second }
        )) { target in
            SubtitlePicker { url in
                if let url = url, let item = engine.currentItem {
                    if store.attachSubtitle(stagedURL: url, to: item, second: target.second) {
                        if target.second {
                            settings.dualSubtitles = true
                        }
                        settings.subtitlesEnabled = true
                        engine.subtitlesOn = true
                        engine.reloadSubtitles()
                        showIndicator("Ondertitel gekoppeld", icon: "captions.bubble.fill")
                    }
                }
                subtitleImportSecond = nil
            }
            .ignoresSafeArea()
        }
        .onAppear {
            scheduleHide()
            applyOrientationPreference()
        }
        .onDisappear {
            hideTask?.cancel()
            singleTapTask?.cancel()
            longPressTask?.cancel()
            engine.stop()
            requestOrientation(.all)
        }
    }

    private struct SubtitleImportTarget: Identifiable {
        var second: Bool
        var id: Bool { second }
    }

    // MARK: - Ondertitels (gestileerd, eventueel dubbel)

    private var visibleSubtitleLines: [String] {
        guard settings.subtitlesEnabled else { return [] }
        let candidates = [engine.embeddedSubtitle, engine.srtSubtitle, engine.srt2Subtitle]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        if settings.dualSubtitles {
            return Array(candidates.prefix(2))
        }
        return Array(candidates.prefix(1))
    }

    private var subtitleOverlay: some View {
        VStack {
            Spacer()
            VStack(spacing: 6) {
                ForEach(Array(visibleSubtitleLines.enumerated()), id: \.offset) { index, line in
                    Text(line)
                        .font(.system(size: index == 0 ? settings.subtitleFontSize : settings.subtitleFontSize - 2,
                                      weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(settings.subtitleColor.color)
                        .shadow(color: .black, radius: 2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            settings.subtitleBackground ? Color.black.opacity(0.55) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, settings.subtitlePosition.bottomPadding + (controlsVisible ? 56 : 0))
        }
        .allowsHitTesting(false)
    }

    // MARK: - Bediening (glazen pillen)

    private var glassPill: Color {
        Color.white.opacity(0.14)
    }

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            // Bovenbalk: X links, acties rechts (PiP rechtsboven)
            HStack(spacing: 12) {
                circleButton(icon: "xmark") {
                    dismiss()
                }
                Text(engine.displayTitle)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                Spacer()

                Menu {
                    Button {
                        captureScreenshot(saveToPhotos: true)
                    } label: {
                        Label("Save Screenshot", systemImage: "photo.badge.arrow.down")
                    }
                    Button {
                        captureScreenshot(saveToPhotos: false)
                    } label: {
                        Label("Share Screenshot", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    circleLabel(icon: "camera")
                }

                if engine.currentItem != nil {
                    circleButton(icon: cast.isCasting ? "tv.fill" : "tv",
                                 tint: cast.isCasting ? settings.accent.color : .white) {
                        showCastSheet = true
                        scheduleHide()
                    }
                    AirPlayButton()
                        .frame(width: 42, height: 42)
                        .background(glassPill, in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                }

                if engine.isPiPSupported {
                    circleButton(icon: "pip.enter") {
                        engine.togglePiP()
                        scheduleHide()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            Spacer()

            // Onderin: glazen pillen
            HStack(spacing: 10) {
                // −skip / play-pauze / +skip in één pil
                HStack(spacing: 18) {
                    Button {
                        engine.skip(by: -settings.skipInterval)
                        showIndicator("−\(Int(settings.skipInterval)) s", icon: "gobackward")
                        Haptics.tap(enabled: settings.haptics)
                        scheduleHide()
                    } label: {
                        Image(systemName: skipIcon(backward: true))
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                    Button {
                        engine.togglePlayPause()
                        Haptics.tap(enabled: settings.haptics)
                        scheduleHide()
                    } label: {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                    Button {
                        engine.skip(by: settings.skipInterval)
                        showIndicator("+\(Int(settings.skipInterval)) s", icon: "goforward")
                        Haptics.tap(enabled: settings.haptics)
                        scheduleHide()
                    } label: {
                        Image(systemName: skipIcon(backward: false))
                            .font(.title3)
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                .environment(\.colorScheme, .dark)

                // Scrub-pil
                ScrubberPill(engine: engine) {
                    scheduleHide()
                }

                // Panelen-pil rechts
                HStack(spacing: 18) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showTracksPanel.toggle()
                            showPlaybackPanel = false
                        }
                        scheduleHide()
                    } label: {
                        Image(systemName: "captions.bubble")
                            .font(.title3)
                            .foregroundStyle(showTracksPanel ? settings.accent.color : .white)
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showPlaybackPanel.toggle()
                            showTracksPanel = false
                        }
                        scheduleHide()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title3)
                            .foregroundStyle(showPlaybackPanel ? settings.accent.color : .white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
                .environment(\.colorScheme, .dark)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
    }

    private func skipIcon(backward: Bool) -> String {
        let interval = Int(settings.skipInterval)
        let known = [5, 10, 15, 30, 45, 60, 75, 90]
        if known.contains(interval) {
            return backward ? "gobackward.\(interval)" : "goforward.\(interval)"
        }
        return backward ? "gobackward" : "goforward"
    }

    private func circleLabel(icon: String, tint: Color = .white) -> some View {
        Image(systemName: icon)
            .font(.body.weight(.semibold))
            .foregroundStyle(tint)
            .frame(width: 42, height: 42)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
            .environment(\.colorScheme, .dark)
    }

    private func circleButton(icon: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            circleLabel(icon: icon, tint: tint)
        }
    }

    // MARK: - Panelen (glazen kaart rechts)

    private func panelContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack {
            Spacer()
            ScrollView {
                content()
                    .padding(18)
            }
            .frame(width: 330)
            .frame(maxHeight: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.16), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .padding(.trailing, 14)
            .padding(.vertical, 64)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    private func panelSectionTitle(_ title: String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline.bold())
                .foregroundStyle(.white)
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(height: 1)
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var playbackPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            panelSectionTitle("Playback")

            // Snelheid 0,1×–4× met fijne −/+
            HStack(spacing: 12) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 24)
                Text("Speed")
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    engine.setRate(engine.rate - 0.1)
                    Haptics.tap(enabled: settings.haptics)
                } label: {
                    Image(systemName: "minus")
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                Text(Format.speed(engine.rate))
                    .font(.body.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 52)
                Button {
                    engine.setRate(engine.rate + 0.1)
                    Haptics.tap(enabled: settings.haptics)
                } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
            }
            .padding(.vertical, 6)

            // Mode: Play Once / Loop / Playlist / Shuffle
            HStack(spacing: 12) {
                Image(systemName: engine.repeatMode.iconName)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 24)
                Text("Mode")
                    .foregroundStyle(.white)
                Spacer()
                Menu {
                    ForEach(RepeatMode.allCases) { mode in
                        Button {
                            engine.repeatMode = mode
                            settings.repeatMode = mode
                        } label: {
                            if engine.repeatMode == mode {
                                Label(mode.label, systemImage: "checkmark")
                            } else {
                                Text(mode.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(engine.repeatMode.label)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.vertical, 6)

            HStack(spacing: 12) {
                Button {
                    engine.previous()
                } label: {
                    Label("Previous", systemImage: "backward.end.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                Button {
                    engine.next()
                } label: {
                    Label("Next", systemImage: "forward.end.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            .padding(.vertical, 6)

            panelSectionTitle("Video")

            Toggle(isOn: $settings.enhancedQuality) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Enhanced Quality", systemImage: "sparkles.tv")
                        .foregroundStyle(.white)
                    Text("Improved upscaling and downscaling")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .tint(settings.accent.color)
            .onChange(of: settings.enhancedQuality) { _, _ in applyPlaybackOptions() }

            Toggle(isOn: $settings.hdrPlayback) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("HDR Playback", systemImage: "sun.max")
                        .foregroundStyle(.white)
                    Text("Alleen bij HDR-video's op een HDR-scherm")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .tint(settings.accent.color)
            .onChange(of: settings.hdrPlayback) { _, _ in applyPlaybackOptions() }

            Group {
            panelSectionTitle("Audio")

            HStack(spacing: 12) {
                Image(systemName: "person.wave.2")
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Spatial Audio")
                        .foregroundStyle(.white)
                    Text(settings.spatialAudio.detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Menu {
                    ForEach(SpatialAudioMode.allCases) { mode in
                        Button {
                            settings.spatialAudio = mode
                            applyPlaybackOptions()
                        } label: {
                            if settings.spatialAudio == mode {
                                Label(mode.label, systemImage: "checkmark")
                            } else {
                                Text(mode.label)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(settings.spatialAudio.label)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.vertical, 6)

            HStack(spacing: 12) {
                Image(systemName: "speaker.wave.3")
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 24)
                Text("Boost")
                    .foregroundStyle(.white)
                Spacer()
                Menu {
                    ForEach([1.0, 1.25, 1.5, 1.75, 2.0] as [Double], id: \.self) { boost in
                        Button {
                            settings.audioBoost = boost
                            applyPlaybackOptions()
                        } label: {
                            if settings.audioBoost == boost {
                                Label(Format.speed(boost), systemImage: "checkmark")
                            } else {
                                Text(Format.speed(boost))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(Format.speed(settings.audioBoost))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.vertical, 6)

            panelSectionTitle("Interface")

            Toggle(isOn: $settings.haptics) {
                Label("Haptics", systemImage: "hand.tap")
                    .foregroundStyle(.white)
            }
            .tint(settings.accent.color)

            Toggle(isOn: Binding(
                get: { engine.subtitlesOn },
                set: { newValue in
                    engine.subtitlesOn = newValue
                    settings.subtitlesEnabled = newValue
                    engine.refreshSubtitles()
                }
            )) {
                Label("Subtitles", systemImage: "captions.bubble")
                    .foregroundStyle(.white)
            }
            .tint(settings.accent.color)

            HStack(spacing: 12) {
                Image(systemName: "textformat.size")
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 24)
                Text("Subtitle Size")
                    .foregroundStyle(.white)
                Spacer()
                Button {
                    settings.subtitleFontSize = max(settings.subtitleFontSize - 1, 13)
                } label: {
                    Image(systemName: "minus")
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                Text("\(Int(settings.subtitleFontSize))")
                    .foregroundStyle(.white)
                    .frame(width: 28)
                Button {
                    settings.subtitleFontSize = min(settings.subtitleFontSize + 1, 30)
                } label: {
                    Image(systemName: "plus")
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
            }
            .padding(.vertical, 6)
            }
        }
    }

    private func applyPlaybackOptions() {
        engine.updatePlaybackOptions(
            spatialAudio: settings.spatialAudio,
            boost: settings.audioBoost,
            enhancedQuality: settings.enhancedQuality,
            hdr: settings.hdrPlayback
        )
    }

    private var tracksPanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            panelSectionTitle("Video")
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(settings.accent.color)
                Text(engine.videoInfoText.isEmpty ? "Video" : engine.videoInfoText)
                    .foregroundStyle(.white)
            }
            .padding(.vertical, 6)

            panelSectionTitle("Audio")
            trackRow(name: "Off", detail: "", selected: engine.selectedAudioIndex < 0) {
                engine.selectAudio(index: -1)
            }
            ForEach(engine.audioOptions) { option in
                trackRow(name: option.name, detail: option.detail,
                         selected: engine.selectedAudioIndex == option.id) {
                    engine.selectAudio(index: option.id)
                }
            }
            if engine.audioOptions.isEmpty {
                Text("No audio tracks")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.vertical, 4)
            }

            Group {
            panelSectionTitle("Subtitles")
            trackRow(name: "Off", detail: "", selected: engine.selectedSubtitleIndex < 0 && !engine.hasSubtitles) {
                engine.selectSubtitle(index: -1)
                settings.subtitlesEnabled = false
                engine.subtitlesOn = false
                engine.refreshSubtitles()
            }
            ForEach(engine.subtitleOptions) { option in
                trackRow(name: option.name, detail: option.detail,
                         selected: engine.selectedSubtitleIndex == option.id) {
                    settings.subtitlesEnabled = true
                    engine.subtitlesOn = true
                    engine.selectSubtitle(index: option.id)
                }
            }
            if engine.hasSubtitles {
                trackRow(name: "Imported (.srt)", detail: "first track", selected: true) {
                    settings.subtitlesEnabled = true
                    engine.subtitlesOn = true
                    engine.refreshSubtitles()
                }
            }
            if engine.hasSubtitles2 {
                trackRow(name: "Imported (.srt)", detail: "second track", selected: settings.dualSubtitles) {
                    settings.dualSubtitles.toggle()
                }
            }

            if engine.currentItem != nil {
                Button {
                    subtitleImportSecond = false
                } label: {
                    Label("Import Subtitles", systemImage: "square.and.arrow.down")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                Button {
                    subtitleImportSecond = true
                } label: {
                    Label("Import Second Subtitle", systemImage: "captions.bubble")
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                }
                Toggle(isOn: $settings.dualSubtitles) {
                    Text("Dual Subtitles")
                        .foregroundStyle(.white)
                }
                .tint(settings.accent.color)
                .padding(.vertical, 4)
            }
            }
        }
    }

    private func trackRow(name: String, detail: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(selected ? settings.accent.color : Color.clear)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .foregroundStyle(.white)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                Spacer()
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
    }

    // MARK: - Screenshot

    private func captureScreenshot(saveToPhotos: Bool) {
        scheduleHide()
        Task {
            guard let image = await engine.captureFrame() else {
                showIndicator("Screenshot mislukt", icon: "exclamationmark.triangle")
                return
            }
            if saveToPhotos {
                let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard status == .authorized || status == .limited else {
                    showIndicator("Geen toestemming voor Foto's", icon: "lock")
                    return
                }
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetChangeRequest.creationRequestForAsset(from: image)
                    }
                    Haptics.success(enabled: settings.haptics)
                    showIndicator("Screenshot bewaard in Foto's", icon: "checkmark.circle.fill")
                } catch {
                    showIndicator("Bewaren mislukt", icon: "exclamationmark.triangle")
                }
            } else {
                screenshotShare = ScreenshotShareItem(image: image)
            }
        }
    }

    // MARK: - Oriëntatie

    private func applyOrientationPreference() {
        guard settings.matchVideoOrientation,
              let item = engine.currentItem,
              item.width > 0, item.height > 0 else { return }
        if item.width >= item.height {
            requestOrientation(.landscape)
        } else {
            requestOrientation(.portrait)
        }
    }

    private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        if #available(iOS 16.0, *) {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        }
        UIViewController.attemptRotationToDeviceOrientation()
    }

    // MARK: - Gebaren (exact zoals Gestures-screenshot)
    //
    // Show or Hide Controls (tik overal) en Change Zoom Level (knijpen)
    // hebben geen toggle en staan altijd aan. De rest heeft een eigen
    // toggle in Instellingen → Gestures. Zones: centrum = middelste
    // gebied, randen = buitenste delen links/rechts. Richting wordt per
    // veeg vastgezet (horizontaal = Seek, verticaal aan rand =
    // Volume/Brightness), zodat gebaren elkaar niet breken.

    private func gestureLayer(size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        handleDragChanged(value, size: size)
                    }
                    .onEnded { value in
                        handleDragEnded(value, size: size)
                    }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onEnded { scale in
                        // Change Zoom Level: altijd aan, geen toggle.
                        if scale > 1.15, !fillMode {
                            fillMode = true
                            showIndicator("Fill", icon: "arrow.up.left.and.arrow.down.right")
                            Haptics.tap(enabled: settings.haptics)
                        } else if scale < 0.87, fillMode {
                            fillMode = false
                            showIndicator("Fit", icon: "arrow.down.right.and.arrow.up.left")
                            Haptics.tap(enabled: settings.haptics)
                        }
                    }
            )
    }

    private func handleDragChanged(_ value: DragGesture.Value, size: CGSize) {
        if dragStart == nil {
            dragStart = value.startLocation
            dragStartTime = Date()
            lastDragY = value.location.y
            verticalAdjusted = false
            verticalIsBrightness = false
            dragDirectionLocked = false
            seekAdjusted = false
            seekStartValue = engine.clock.currentTime
            seekTarget = engine.clock.currentTime
            gestureVolume = SystemVolumeView.currentVolume
            gestureBrightness = UIScreen.main.brightness
            startLongPressTimer()
            return
        }

        let dy = value.location.y - lastDragY
        lastDragY = value.location.y
        let totalDy = abs(value.translation.height)
        let totalDx = abs(value.translation.width)

        // Bewegen betekent: geen tap-and-hold meer.
        if max(totalDx, totalDy) > 12, !isLongPressing {
            longPressTask?.cancel()
        }
        if isLongPressing { return }

        // Richting vastzetten zodra de veeg duidelijk is.
        if !dragDirectionLocked {
            if totalDy > 24, totalDy > totalDx {
                dragDirectionLocked = true
                longPressTask?.cancel()
                let startX = value.startLocation.x
                if startX < size.width * 0.25, settings.gestureBrightnessEdge {
                    // Brightness: verticaal vegen aan de linkerrand.
                    verticalAdjusted = true
                    verticalIsBrightness = true
                } else if startX > size.width * 0.75, settings.gestureVolumeEdge {
                    // Volume: verticaal vegen aan de rechterrand.
                    verticalAdjusted = true
                    verticalIsBrightness = false
                }
            } else if totalDx > 24, totalDx > totalDy {
                dragDirectionLocked = true
                longPressTask?.cancel()
                if settings.gestureSeekSwipe {
                    seekAdjusted = true
                }
            }
        }

        if verticalAdjusted {
            let change = -dy / 300
            if verticalIsBrightness {
                gestureBrightness = min(max(gestureBrightness + change, 0), 1)
                UIScreen.main.brightness = gestureBrightness
                showIndicator("\(Int(gestureBrightness * 100))%", icon: "sun.max.fill", sticky: true)
            } else {
                gestureVolume = min(max(gestureVolume + Float(change), 0), 1)
                SystemVolumeView.setVolume(gestureVolume)
                showIndicator("\(Int(gestureVolume * 100))%", icon: "speaker.wave.2.fill", sticky: true)
            }
        } else if seekAdjusted {
            // Seek: horizontaal vegen spoelt, met tijd-indicator.
            let duration = engine.clock.duration
            let span = min(max(duration, 60), 600)
            let delta = Double(value.translation.width) / Double(max(size.width, 1)) * span
            seekTarget = min(max(seekStartValue + delta, 0), max(duration, 0))
            let applied = seekTarget - seekStartValue
            let sign = applied >= 0 ? "+" : "−"
            showIndicator("\(Format.duration(seekTarget)) (\(sign)\(Format.duration(abs(applied))))",
                          icon: applied >= 0 ? "goforward" : "gobackward",
                          sticky: true)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, size: CGSize) {
        let startTime = dragStartTime ?? Date()
        let duration = Date().timeIntervalSince(startTime)
        let movement = max(abs(value.translation.width), abs(value.translation.height))
        dragStart = nil
        dragStartTime = nil
        longPressTask?.cancel()

        if isLongPressing {
            isLongPressing = false
            engine.setRate(rateBeforeLongPress)
            hideIndicator()
            return
        }
        if seekAdjusted {
            seekAdjusted = false
            engine.seek(to: seekTarget)
            showIndicator(Format.duration(seekTarget),
                          icon: seekTarget >= seekStartValue ? "goforward" : "gobackward")
            Haptics.tap(enabled: settings.haptics)
            if controlsVisible { scheduleHide() }
            return
        }
        if verticalAdjusted {
            verticalAdjusted = false
            hideIndicator()
            return
        }
        guard duration < 0.35, movement < 12 else { return }

        // Een 2-vinger tik is al afgehandeld; negeer deze enkelvoudige tik.
        if let suppress = suppressTapUntil, Date() < suppress {
            return
        }

        // Tik met open paneel sluit het paneel.
        if showPlaybackPanel || showTracksPanel {
            singleTapTask?.cancel()
            withAnimation(.easeInOut(duration: 0.2)) {
                showPlaybackPanel = false
                showTracksPanel = false
            }
            scheduleHide()
            return
        }

        let x = value.location.x
        let y = value.location.y
        let isCenter = x >= size.width * 0.35 && x <= size.width * 0.65
            && y >= size.height * 0.30 && y <= size.height * 0.70
        let isLeftEdge = x < size.width * 0.35
        let isRightEdge = x > size.width * 0.65
        let isEdge = isLeftEdge || isRightEdge

        // Play or Pause (Center): tik in het centrumgebied.
        if isCenter, settings.gestureCenterPlayPause {
            singleTapTask?.cancel()
            lastTapTime = nil
            togglePlayPauseWithIndicator()
            return
        }

        // Skip: dubbeltik op de linker- of rechterrand.
        let now = Date()
        if settings.gestureDoubleTapSkip, isEdge,
           let lastTap = lastTapTime,
           now.timeIntervalSince(lastTap) < 0.35,
           lastTapSideLeft == isLeftEdge {
            singleTapTask?.cancel()
            lastTapTime = nil
            let delta = isLeftEdge ? -settings.skipInterval : settings.skipInterval
            engine.skip(by: delta)
            showIndicator("\(isLeftEdge ? "−" : "+")\(Int(settings.skipInterval)) s",
                          icon: isLeftEdge ? "gobackward" : "goforward")
            Haptics.tap(enabled: settings.haptics)
            if controlsVisible { scheduleHide() }
            return
        }

        // Show or Hide Controls: tik overal. Aan een rand wachten we kort
        // op een mogelijke tweede tik (Skip), elders direct.
        lastTapTime = isEdge ? now : nil
        lastTapSideLeft = isLeftEdge
        singleTapTask?.cancel()
        let delay: UInt64 = (settings.gestureDoubleTapSkip && isEdge) ? 350_000_000 : 0
        singleTapTask = Task {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                toggleControls()
            }
        }
    }

    private func togglePlayPauseWithIndicator() {
        engine.togglePlayPause()
        showIndicator(engine.isPlaying ? "Play" : "Pause",
                      icon: engine.isPlaying ? "play.fill" : "pause.fill")
        Haptics.tap(enabled: settings.haptics)
        if controlsVisible { scheduleHide() }
    }

    /// Play or Pause: tik met twee vingers.
    private func handleTwoFingerTap() {
        suppressTapUntil = Date().addingTimeInterval(0.6)
        singleTapTask?.cancel()
        guard !showPlaybackPanel, !showTracksPanel else { return }
        togglePlayPauseWithIndicator()
    }

    /// Save Screenshot: veeg omlaag met drie vingers.
    private func handleScreenshotSwipe() {
        suppressTapUntil = Date().addingTimeInterval(0.6)
        singleTapTask?.cancel()
        guard !showPlaybackPanel, !showTracksPanel else { return }
        captureScreenshot(saveToPhotos: true)
    }

    private func startLongPressTimer() {
        // Playback Speed (2×): tap and hold (standaard uit).
        guard settings.gestureLongPressSpeed else { return }
        longPressTask?.cancel()
        longPressTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard dragStart != nil, !verticalAdjusted, !seekAdjusted,
                      engine.isPlaying else { return }
                rateBeforeLongPress = engine.rate
                isLongPressing = true
                engine.setRate(2.0)
                showIndicator("2×", icon: "forward.fill", sticky: true)
                Haptics.tap(enabled: settings.haptics)
            }
        }
    }

    // MARK: - Helpers

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            controlsVisible.toggle()
        }
        if controlsVisible {
            scheduleHide()
        } else {
            hideTask?.cancel()
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if engine.isPlaying, !showPlaybackPanel, !showTracksPanel {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        controlsVisible = false
                    }
                }
            }
        }
    }

    private func showIndicator(_ text: String, icon: String? = nil, sticky: Bool = false) {
        withAnimation(.easeInOut(duration: 0.15)) {
            indicatorText = text
            indicatorIcon = icon
        }
        guard !sticky else { return }
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            await MainActor.run {
                hideIndicator()
            }
        }
    }

    private func hideIndicator() {
        withAnimation(.easeInOut(duration: 0.2)) {
            indicatorText = nil
            indicatorIcon = nil
        }
    }
}

// MARK: - Scrub-pil (observeert alleen de klok)

private struct ScrubberPill: View {
    @ObservedObject var engine: PlayerEngine
    @ObservedObject private var clock: PlayerClock
    var onInteraction: () -> Void

    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false

    init(engine: PlayerEngine, onInteraction: @escaping () -> Void) {
        _engine = ObservedObject(wrappedValue: engine)
        _clock = ObservedObject(wrappedValue: engine.clock)
        self.onInteraction = onInteraction
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(Format.duration(isScrubbing ? scrubValue : clock.currentTime))
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.white)
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : clock.currentTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(clock.duration, 1)
            ) { editing in
                if editing {
                    isScrubbing = true
                    scrubValue = clock.currentTime
                } else {
                    isScrubbing = false
                    engine.seek(to: scrubValue)
                }
                onInteraction()
            }
            .tint(.white)
            Text(Format.duration(clock.duration))
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Multi-touch gebaren (UIKit-recognizers op het venster)
//
// SwiftUI kan geen 2-vinger tik of 3-vinger veeg herkennen. Deze
// representable hangt UIKit-recognizers aan het venster, zonder touches
// weg te nemen van de SwiftUI-gebaren eronder (simultaan herkennen,
// cancelsTouchesInView = false). De overlay zelf vangt geen touches.

struct MultiTouchGestures: UIViewRepresentable {
    var twoFingerTapEnabled: Bool
    var screenshotSwipeEnabled: Bool
    var onTwoFingerTap: () -> Void
    var onScreenshotSwipe: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onTwoFingerTap: () -> Void = {}
        var onScreenshotSwipe: () -> Void = {}
        var twoFingerTapEnabled = true
        var screenshotSwipeEnabled = false

        private(set) lazy var twoFingerTap: UITapGestureRecognizer = {
            let recognizer = UITapGestureRecognizer(
                target: self, action: #selector(handleTwoFingerTap))
            recognizer.numberOfTouchesRequired = 2
            recognizer.numberOfTapsRequired = 1
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            return recognizer
        }()

        private(set) lazy var screenshotSwipe: UISwipeGestureRecognizer = {
            let recognizer = UISwipeGestureRecognizer(
                target: self, action: #selector(handleScreenshotSwipe))
            recognizer.direction = .down
            recognizer.numberOfTouchesRequired = 3
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            return recognizer
        }()

        func attach(to window: UIWindow?) {
            guard let window = window else { return }
            if twoFingerTap.view !== window {
                twoFingerTap.view?.removeGestureRecognizer(twoFingerTap)
                window.addGestureRecognizer(twoFingerTap)
            }
            if screenshotSwipe.view !== window {
                screenshotSwipe.view?.removeGestureRecognizer(screenshotSwipe)
                window.addGestureRecognizer(screenshotSwipe)
            }
            twoFingerTap.isEnabled = twoFingerTapEnabled
            screenshotSwipe.isEnabled = screenshotSwipeEnabled
        }

        func detach() {
            twoFingerTap.view?.removeGestureRecognizer(twoFingerTap)
            screenshotSwipe.view?.removeGestureRecognizer(screenshotSwipe)
        }

        @objc private func handleTwoFingerTap() {
            onTwoFingerTap()
        }

        @objc private func handleScreenshotSwipe() {
            onScreenshotSwipe()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onTwoFingerTap = onTwoFingerTap
        coordinator.onScreenshotSwipe = onScreenshotSwipe
        coordinator.twoFingerTapEnabled = twoFingerTapEnabled
        coordinator.screenshotSwipeEnabled = screenshotSwipeEnabled
        if let window = uiView.window {
            coordinator.attach(to: window)
        } else {
            DispatchQueue.main.async {
                coordinator.attach(to: uiView.window)
            }
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }
}

import SwiftUI

// Settings als gegroepeerde lijst met gekleurde icoon-tegels en
// subpagina's: Opslaggebruik, Afspelen, Interface, Integratie, Smart TV.

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var engine: PlayerEngine

    @State private var showURLImport = false
    @State private var showWiFiTransfer = false
    @State private var remotePlayback: RemotePlayback?

    var body: some View {
        NavigationStack {
            List {
                // Exacte structuur zoals OutPlayer (zie opties-kaart);
                // extra Aman-opties staan ná de exacte rijen per sectie.
                Section {
                    NavigationLink {
                        StorageSettingsView()
                    } label: {
                        SettingsRow(icon: "internaldrive.fill", color: .gray,
                                    title: Format.fileSize(store.totalSize),
                                    value: "\(store.videos.count) videos")
                    }
                } header: {
                    Text("STORAGE USAGE")
                }

                Section {
                    NavigationLink {
                        LanguagesSettingsView()
                    } label: {
                        SettingsRow(icon: "globe", color: .blue,
                                    title: "Languages",
                                    value: LanguageChoice.label(for: settings.preferredAudioLanguage))
                    }
                    HStack(spacing: 12) {
                        SettingsIcon(icon: settings.repeatMode.iconName, color: .purple)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mode")
                            Text(settings.repeatMode.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.repeatMode) {
                            ForEach(RepeatMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                    }
                    Toggle(isOn: $settings.continueInBackground) {
                        SettingsRow(icon: "rectangle.on.rectangle", color: .black,
                                    title: "Continue in Background", value: "")
                    }
                    Toggle(isOn: $settings.hdrPlayback) {
                        SettingsRow(icon: "sun.max.fill", color: .blue,
                                    title: "HDR Playback", value: "")
                    }
                    HStack(spacing: 12) {
                        SettingsIcon(icon: "person.wave.2.fill", color: .red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Spatial Audio")
                            Text("Fixed en Head Tracked zetten ruimtelijk geluid aan; head tracking volgt alleen met een ondersteunde koptelefoon (bv. AirPods) en de Spatial Audio-instelling in het Bedieningspaneel.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.spatialAudio) {
                            ForEach(SpatialAudioMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                    }
                    // Extra Aman-opties (ná de exacte PLAYBACK-rijen)
                    HStack(spacing: 12) {
                        SettingsIcon(icon: "gauge.with.dots.needle.50percent", color: .gray)
                        Text("Playback Speed")
                        Spacer()
                        Picker("", selection: $settings.defaultSpeed) {
                            ForEach([0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0, 4.0] as [Double], id: \.self) { speed in
                                Text(Format.speed(speed)).tag(speed)
                            }
                        }
                        .labelsHidden()
                    }
                    HStack(spacing: 12) {
                        SettingsIcon(icon: "goforward", color: .teal)
                        Text("Skip Interval")
                        Spacer()
                        Picker("", selection: $settings.skipInterval) {
                            ForEach([5.0, 10.0, 15.0, 20.0, 30.0, 45.0, 60.0] as [Double], id: \.self) { interval in
                                Text("\(Int(interval)) s").tag(interval)
                            }
                        }
                        .labelsHidden()
                    }
                    NavigationLink {
                        SubtitleSettingsView()
                    } label: {
                        SettingsRow(icon: "captions.bubble.fill", color: .green,
                                    title: "Subtitle Customization", value: settings.subtitlesEnabled ? "On" : "Off")
                    }
                    Group {
                    Toggle(isOn: $settings.enhancedQuality) {
                        SettingsRow(icon: "sparkles.tv", color: .indigo,
                                    title: "Enhanced Quality", value: "")
                    }
                    Toggle(isOn: $settings.resumeEnabled) {
                        SettingsRow(icon: "arrow.counterclockwise", color: .orange,
                                    title: "Resume Playback", value: "")
                    }
                    Toggle(isOn: $settings.autoPiP) {
                        SettingsRow(icon: "pip", color: .gray,
                                    title: "Auto Picture in Picture", value: "")
                    }
                    }
                } header: {
                    Text("PLAYBACK")
                }

                Section {
                    NavigationLink {
                        GesturesSettingsView()
                    } label: {
                        SettingsRow(icon: "hand.tap.fill", color: .gray,
                                    title: "Gestures", value: "")
                    }
                    Toggle(isOn: $settings.haptics) {
                        SettingsRow(icon: "hand.point.up.left.fill", color: .gray,
                                    title: "Haptics", value: "")
                    }
                    Toggle(isOn: $settings.matchVideoOrientation) {
                        SettingsRow(icon: "rectangle.2.swap", color: .gray,
                                    title: "Match Video Orientation", value: "")
                    }
                    // Extra Aman-optie (ná de exacte INTERFACE-rijen)
                    NavigationLink {
                        AppearanceSettingsView()
                    } label: {
                        SettingsRow(icon: "paintpalette.fill", color: .purple,
                                    title: "Appearance", value: settings.appearance.label)
                    }
                } header: {
                    Text("INTERFACE")
                }

                Section {
                    Button {
                        showURLImport = true
                    } label: {
                        SettingsRow(icon: "link", color: .purple,
                                    title: "URL", value: "")
                    }
                    // Extra Aman-opties (ná de exacte INTEGRATION-rij)
                    NavigationLink {
                        SmartTVSettingsView()
                    } label: {
                        SettingsRow(icon: "tv.fill", color: .indigo,
                                    title: "Smart TV", value: "AirPlay + DLNA")
                    }
                    Button {
                        showWiFiTransfer = true
                    } label: {
                        SettingsRow(icon: "wifi", color: .blue,
                                    title: "Wi-Fi Transfer", value: "Via browser")
                    }
                } header: {
                    Text("INTEGRATION")
                }

                Section {
                    NavigationLink {
                        InfoSettingsView()
                    } label: {
                        SettingsRow(icon: "info.circle.fill", color: .teal,
                                    title: "About", value: "Version 2.0")
                    }
                } header: {
                    Text("ABOUT")
                }
            }
            .navigationTitle("Settings")
            .sheet(isPresented: $showURLImport) {
                URLImportView(
                    onStream: { url in
                        remotePlayback = RemotePlayback(url: url, title: url.lastPathComponent)
                    },
                    onDownload: { url in
                        Task { await store.downloadVideo(from: url) }
                    }
                )
            }
            .sheet(isPresented: $showWiFiTransfer) {
                WiFiTransferView(store: store, folderID: nil)
            }
            .fullScreenCover(item: $remotePlayback) { remote in
                PlayerView(engine: engine)
                    .onAppear {
                        engine.configure(settings: settings)
                        engine.startRemote(url: remote.url, title: remote.title)
                    }
            }
        }
    }
}

struct SettingsIcon: View {
    var icon: String
    var color: Color

    var body: some View {
        Image(systemName: icon)
            .font(.subheadline)
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 8))
    }
}

struct SettingsRow: View {
    var icon: String
    var color: Color
    var title: String
    var value: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(icon: icon, color: color)
            Text(title)
                .foregroundStyle(.primary)
            Spacer()
            if !value.isEmpty {
                Text(value)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Talen

struct LanguagesSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section {
                NavigationLink {
                    LanguagePickerView(title: "Audio Language",
                                       selection: $settings.preferredAudioLanguage)
                } label: {
                    HStack {
                        Text("Audio Language")
                        Spacer()
                        Text(LanguageChoice.label(for: settings.preferredAudioLanguage))
                            .foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    LanguagePickerView(title: "Subtitle Language",
                                       selection: $settings.preferredSubtitleLanguage)
                } label: {
                    HStack {
                        Text("Subtitle Language")
                        Spacer()
                        Text(LanguageChoice.label(for: settings.preferredSubtitleLanguage))
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Alle populaire talen staan in de lijst; zoek op naam. Als een video meerdere audio- of ondertitelsporen heeft, kiest de app automatisch je voorkeurstaal. In de speler kun je per video altijd een ander spoor kiezen via het ondertitel-icoon.")
            }
        }
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Doorzoekbare taallijst met vinkje; "Automatisch" staat bovenaan.
struct LanguagePickerView: View {
    var title: String
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filteredOptions: [(code: String, label: String)] {
        guard !searchText.isEmpty else { return LanguageChoice.options }
        return LanguageChoice.options.filter { option in
            option.label.localizedStandardContains(searchText)
                || option.code.localizedStandardContains(searchText)
        }
    }

    var body: some View {
        List {
            ForEach(filteredOptions, id: \.code) { option in
                Button {
                    selection = option.code
                    dismiss()
                } label: {
                    HStack {
                        Text(option.label)
                            .foregroundStyle(.primary)
                        Spacer()
                        if selection == option.code {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.blue)
                                .fontWeight(.semibold)
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Gebaren

struct GesturesSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section {
                GestureRow(title: "Show or Hide Controls",
                           subtitle: "Tap anywhere",
                           toggle: nil)
                GestureRow(title: "Change Zoom Level",
                           subtitle: "Pinch with two fingers",
                           toggle: nil)
            }
            Section {
                GestureRow(title: "Play or Pause",
                           subtitle: "Tap with two fingers",
                           toggle: $settings.gestureTwoFingerPlayPause)
                GestureRow(title: "Play or Pause (Center)",
                           subtitle: "Tap in the center area",
                           toggle: $settings.gestureCenterPlayPause)
                GestureRow(title: "Seek",
                           subtitle: "Swipe left or right",
                           toggle: $settings.gestureSeekSwipe)
                GestureRow(title: "Skip",
                           subtitle: "Double tap on the left or right edge",
                           toggle: $settings.gestureDoubleTapSkip)
                GestureRow(title: "Save Screenshot",
                           subtitle: "Swipe down with three fingers",
                           toggle: $settings.gestureScreenshotSwipe)
                GestureRow(title: "Playback Speed (2×)",
                           subtitle: "Tap and hold",
                           toggle: $settings.gestureLongPressSpeed)
            }
            Section {
                GestureRow(title: "Volume",
                           subtitle: "Swipe up or down on the right edge",
                           toggle: $settings.gestureVolumeEdge)
                GestureRow(title: "Brightness",
                           subtitle: "Swipe up or down on the left edge",
                           toggle: $settings.gestureBrightnessEdge)
            }
        }
        .navigationTitle("Gestures")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Eén gebaar-rij zoals de screenshot: titel + uitleg, toggle alleen
/// waar de screenshot er een toont.
struct GestureRow: View {
    var title: String
    var subtitle: String
    var toggle: Binding<Bool>?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let toggle = toggle {
                Toggle("", isOn: toggle)
                    .labelsHidden()
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Ondertitels aanpassen

struct SubtitleSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section {
                Toggle("Show Subtitles", isOn: $settings.subtitlesEnabled)
                Toggle("Dual Subtitles", isOn: $settings.dualSubtitles)
            } footer: {
                Text("Met twee ondertitels tegelijk zie je bijvoorbeeld het ingebedde spoor én een geïmporteerd .srt-bestand, of twee .srt-bestanden. Koppel .srt-bestanden per video in de bibliotheek of in de speler.")
            }

            Section("Appearance") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Font Size")
                        Spacer()
                        Text("\(Int(settings.subtitleFontSize))")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.subtitleFontSize, in: 13...30, step: 1)
                }
                Picker("Color", selection: $settings.subtitleColor) {
                    ForEach(SubtitleColorChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
                Toggle("Background", isOn: $settings.subtitleBackground)
                Picker("Position", selection: $settings.subtitlePosition) {
                    ForEach(SubtitlePositionChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                }
            }

            Section("Preview") {
                ZStack {
                    Color.black
                    Text("Zo zien je ondertitels eruit")
                        .font(.system(size: settings.subtitleFontSize, weight: .semibold))
                        .foregroundStyle(settings.subtitleColor.color)
                        .shadow(color: .black, radius: 2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            settings.subtitleBackground ? Color.black.opacity(0.55) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .padding(.vertical, 18)
                }
                .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Subtitle Customization")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Weergave

struct AppearanceSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section("Day / Night") {
                ForEach(AppearanceMode.allCases) { mode in
                    Button {
                        settings.appearance = mode
                    } label: {
                        HStack {
                            Text(mode.label)
                                .foregroundStyle(.primary)
                            Spacer()
                            if settings.appearance == mode {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(settings.accent.color)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                }
            }

            Section("Accent Color") {
                ForEach(AccentChoice.allCases) { choice in
                    Button {
                        settings.accent = choice
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(choice.color)
                                .frame(width: 26, height: 26)
                            Text(choice.label)
                                .foregroundStyle(.primary)
                            Spacer()
                            if settings.accent == choice {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(choice.color)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Smart TV

struct SmartTVSettingsView: View {
    var body: some View {
        List {
            Section {
                Label("Zorg dat je iPhone en tv op hetzelfde wifi-netwerk zitten.", systemImage: "wifi")
                Label("Open een video en tik op het tv-icoon, of houd een video in de bibliotheek ingedrukt en kies \"Afspelen op Smart TV\".", systemImage: "tv")
                Label("iOS kan de eerste keer vragen om toestemming voor het lokale netwerk. Sta dat toe, anders kan de app je tv niet vinden.", systemImage: "lock.shield")
            } header: {
                Text("Zo werkt het")
            }

            Section {
                Text("DLNA werkt met de meeste smart tv's — Samsung, LG, Sony, Philips en meer — zonder iets op de tv te installeren. De app vindt je tv automatisch in de Smart TV-lijst; Samsung-tv's staan bovenaan.")
                Text("Kies je tv in de lijst en de video speelt op de tv. Pauzeren, spoelen en volume regel je daarna in de app.")
            } header: {
                Text("DLNA (aanbevolen voor Samsung)")
            }

            Section {
                Text("Samsung-tv's vanaf 2018 ondersteunen ook AirPlay 2. Zet dit op de tv aan via Instellingen → Algemeen (of Verbinding) → Apple AirPlay-instellingen → AirPlay aan.")
                Text("Tik daarna in de app op de AirPlay-knop en kies je tv. AirPlay werkt ook met Apple TV en andere AirPlay-tv's.")
            } header: {
                Text("AirPlay op Samsung")
            }

            Section {
                Text("Chromecast wordt in deze versie nog niet ondersteund. Met DLNA en AirPlay werken Samsung en de meeste andere smart tv's al.")
            } header: {
                Text("Chromecast")
            }
        }
        .navigationTitle("Smart TV")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Opslaggebruik (detail + opruimen)

struct StorageSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var confirmDeleteWatched = false
    @State private var confirmDeleteAll = false

    private var sortedBySize: [VideoItem] {
        store.videos.sorted { $0.fileSize > $1.fileSize }
    }

    var body: some View {
        List {
            Section {
                LabeledContent("Total", value: Format.fileSize(store.totalSize))
                LabeledContent("Videos", value: "\(store.videos.count)")
                LabeledContent("Watched", value: "\(store.watchedVideos.count)")
            } footer: {
                Text("Video's staan alleen in deze app op je iPhone. Via de Bestanden-app zie je ze ook terug onder \"Op mijn iPhone\" → Aman Video.")
            }

            if !sortedBySize.isEmpty {
                Section("Per Video (largest first)") {
                    ForEach(sortedBySize) { item in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .lineLimit(1)
                                Text("\(Format.duration(item.duration)) · \(Format.date(item.dateAdded))\(item.watched ? " · bekeken" : "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(Format.fileSize(item.fileSize))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets {
                            store.delete(sortedBySize[index])
                        }
                    }
                }
            }

            Section("Clean Up") {
                Button {
                    store.clearThumbnails()
                } label: {
                    Label("Miniaturen opnieuw maken", systemImage: "photo.on.rectangle.angled")
                }
                Button(role: .destructive) {
                    confirmDeleteWatched = true
                } label: {
                    Label("Bekeken video's verwijderen", systemImage: "checkmark.circle")
                }
                .disabled(store.watchedVideos.isEmpty)
                Button(role: .destructive) {
                    confirmDeleteAll = true
                } label: {
                    Label("Alle video's verwijderen", systemImage: "trash")
                }
                .disabled(store.videos.isEmpty)
            }
        }
        .navigationTitle("Storage Usage")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Bekeken video's verwijderen?",
                            isPresented: $confirmDeleteWatched,
                            titleVisibility: .visible) {
            Button("Verwijder \(store.watchedVideos.count) video's", role: .destructive) {
                store.deleteWatched()
            }
            Button("Annuleer", role: .cancel) {}
        }
        .confirmationDialog("Alle video's verwijderen?",
                            isPresented: $confirmDeleteAll,
                            titleVisibility: .visible) {
            Button("Verwijder alles", role: .destructive) {
                store.deleteAll()
            }
            Button("Annuleer", role: .cancel) {}
        } message: {
            Text("Alle \(store.videos.count) video's worden uit de app verwijderd. Originelen in Foto's of Bestanden blijven bestaan.")
        }
    }
}

// MARK: - Info

struct InfoSettingsView: View {
    var body: some View {
        List {
            Section {
                LabeledContent("App", value: "Aman Video Player")
                LabeledContent("Version", value: "2.0 (build 2)")
            }

            Section {
                Text("MP4, MOV, M4V en 3GP — ook 4K en HDR als je iPhone dat kan. Ondertitels via ingebedde sporen of een .srt-bestand per video. Video's via een directe URL streamen of downloaden kan ook.")
            } header: {
                Text("Supported Formats")
            }

            Section {
                Text("MKV, AVI en WebM kan iOS niet zelf afspelen; die worden in deze versie nog niet ondersteund. Zet zulke bestanden eerst om naar MP4.")
            } header: {
                Text("Not Yet Supported")
            }

            Section {
                Text("Streamen naar je smart tv kan via DLNA (o.a. Samsung, LG, Sony, Philips) en via AirPlay (Apple TV en AirPlay-tv's). Chromecast zit nog niet in deze versie.")
            } header: {
                Text("Smart TV")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

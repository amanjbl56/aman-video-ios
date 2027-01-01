import SwiftUI

// Smart TV-scherm: AirPlay + DLNA-tv's (Samsung bovenaan),
// met bediening tijdens het casten.

struct CastSheetView: View {
    var item: VideoItem

    @EnvironmentObject private var cast: CastController
    @EnvironmentObject private var engine: PlayerEngine
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @StateObject private var discovery = DLNADiscovery()
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false
    @State private var volumeValue: Double = 20

    private var isCastingThisItem: Bool {
        cast.isCasting && cast.castingItemID == item.id
    }

    var body: some View {
        NavigationStack {
            List {
                if isCastingThisItem {
                    castControlsSection
                }

                if case .failed(let message) = cast.state {
                    Section {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "airplayvideo")
                            .font(.title3)
                            .foregroundStyle(settings.accent.color)
                            .frame(width: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AirPlay")
                                .font(.body.weight(.semibold))
                            Text("Apple TV en tv's met AirPlay 2 (o.a. Samsung vanaf 2018)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        AirPlayButton()
                            .frame(width: 44, height: 44)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Streamen via AirPlay")
                } footer: {
                    Text("Tik op de AirPlay-knop en kies je tv. De video speelt dan vanaf je iPhone op de tv; start de video in de speler als dat nog niet gebeurt.")
                }

                Section {
                    if discovery.isSearching {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Tv's zoeken op je wifi-netwerk…")
                                .foregroundStyle(.secondary)
                        }
                    } else if discovery.devices.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Geen DLNA-tv gevonden")
                                .font(.body.weight(.semibold))
                            Text("Controleer of de tv aan staat en op hetzelfde wifi-netwerk zit als je iPhone. Tik daarna op Vernieuwen.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(discovery.devices) { device in
                            Button {
                                engine.pause()
                                Task { await cast.cast(item: item, to: device) }
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: "tv")
                                        .font(.title3)
                                        .foregroundStyle(settings.accent.color)
                                        .frame(width: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(device.name)
                                                .font(.body.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            if device.isSamsung {
                                                Text("Samsung")
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(settings.accent.color, in: Capsule())
                                            }
                                        }
                                        if !device.subtitle.isEmpty {
                                            Text(device.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if cast.isCasting, cast.deviceName == device.name {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.green)
                                    } else {
                                        Image(systemName: "play.circle")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    Button {
                        Task { await discovery.search() }
                    } label: {
                        Label("Vernieuwen", systemImage: "arrow.clockwise")
                    }
                    .disabled(discovery.isSearching)
                } header: {
                    Text("Streamen via DLNA (smart tv)")
                } footer: {
                    Text("Werkt met de meeste smart tv's (Samsung, LG, Sony, Philips, …) zonder iets op de tv te installeren. Je iPhone en tv moeten op hetzelfde wifi-netwerk zitten. iOS kan vragen om toestemming voor het lokale netwerk; sta dat toe.")
                }
            }
            .navigationTitle("Smart TV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sluit") { dismiss() }
                }
            }
            .task {
                await discovery.search()
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Bediening tijdens het casten

    private var castControlsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "tv.fill")
                        .foregroundStyle(settings.accent.color)
                    Text(statusText)
                        .font(.body.weight(.semibold))
                    Spacer()
                    if case .connecting = cast.state {
                        ProgressView()
                    }
                }

                HStack(spacing: 10) {
                    Text(Format.duration(isScrubbing ? scrubValue : cast.position))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding<Double>(
                            get: { isScrubbing ? scrubValue : cast.position },
                            set: { scrubValue = $0 }
                        ),
                        in: 0.0...max(cast.duration, 1.0)
                    ) { editing in
                        if editing {
                            isScrubbing = true
                            scrubValue = cast.position
                        } else {
                            isScrubbing = false
                            Task { await cast.seek(to: scrubValue) }
                        }
                    }
                    Text(Format.duration(cast.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 28) {
                    Spacer()
                    Button {
                        Task { await cast.seek(to: max(cast.position - 10, 0)) }
                    } label: {
                        Image(systemName: "gobackward.10")
                            .font(.title2)
                    }
                    Button {
                        Task { await cast.togglePlayPause() }
                    } label: {
                        Image(systemName: isPaused ? "play.circle.fill" : "pause.circle.fill")
                            .font(.system(size: 52))
                    }
                    Button {
                        Task { await cast.seek(to: cast.position + 10) }
                    } label: {
                        Image(systemName: "goforward.10")
                            .font(.title2)
                    }
                    Spacer()
                }

                if cast.hasVolumeControl {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill")
                            .foregroundStyle(.secondary)
                        Slider(value: $volumeValue, in: 0.0...100.0) { editing in
                            if !editing {
                                Task { await cast.setVolume(volumeValue) }
                            }
                        }
                        .onAppear { volumeValue = cast.volume }
                        Image(systemName: "speaker.wave.3.fill")
                            .foregroundStyle(.secondary)
                    }
                }

                Button(role: .destructive) {
                    Task { await cast.stopCasting() }
                } label: {
                    Label("Stoppen op tv", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 6)
        } header: {
            Text("Nu op tv")
        }
    }

    private var isPaused: Bool {
        if case .paused = cast.state { return true }
        return false
    }

    private var statusText: String {
        switch cast.state {
        case .connecting(let name): return "Verbinden met \(name)…"
        case .playing(let name): return "Speelt op \(name)"
        case .paused(let name): return "Gepauzeerd op \(name)"
        case .idle: return "Niet aan het casten"
        case .failed: return "Casten mislukt"
        }
    }
}

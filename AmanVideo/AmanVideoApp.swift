import SwiftUI

@main
struct AmanVideoApp: App {
    @StateObject private var store = LibraryStore()
    @StateObject private var settings = AppSettings()
    @StateObject private var engine = PlayerEngine()
    @StateObject private var cast = CastController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(settings)
                .environmentObject(engine)
                .environmentObject(cast)
                .tint(settings.accent.color)
                .preferredColorScheme(settings.appearance.colorScheme)
                .onAppear {
                    engine.urlProvider = { [weak capturedStore = store] item in
                        capturedStore?.videoURL(for: item) ?? URL(fileURLWithPath: "/dev/null")
                    }
                    engine.subtitleURLProvider = { [weak capturedStore = store] item in
                        capturedStore?.subtitleURL(for: item)
                    }
                    engine.subtitle2URLProvider = { [weak capturedStore = store] item in
                        capturedStore?.subtitle2URL(for: item)
                    }
                    engine.onPositionUpdate = { [weak capturedStore = store] itemID, seconds in
                        capturedStore?.updatePosition(itemID: itemID, seconds: seconds)
                    }
                    cast.urlProvider = { [weak capturedStore = store] item in
                        capturedStore?.videoURL(for: item) ?? URL(fileURLWithPath: "/dev/null")
                    }
                    cast.onPositionUpdate = { [weak capturedStore = store] itemID, seconds in
                        capturedStore?.updatePosition(itemID: itemID, seconds: seconds)
                    }
                }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var cast: CastController
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            LibraryView(selectedTab: $selectedTab)
                .tabItem {
                    Label("Library", systemImage: "play.rectangle.on.rectangle.fill")
                }
                .tag(0)
            SettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tag(1)
        }
        .safeAreaInset(edge: .bottom) {
            if cast.isCasting, let name = cast.deviceName {
                HStack(spacing: 10) {
                    Image(systemName: "tv.fill")
                    Text("Speelt op \(name)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Button {
                        Task { await cast.togglePlayPause() }
                    } label: {
                        Image(systemName: "playpause.fill")
                            .font(.title3)
                    }
                    Button {
                        Task { await cast.stopCasting() }
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.title3)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
                .padding(.horizontal, 14)
                .padding(.bottom, 54)
            }
        }
    }
}

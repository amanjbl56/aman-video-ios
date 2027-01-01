import SwiftUI
import UIKit

struct LibraryView: View {
    @Binding var selectedTab: Int

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: PlayerEngine
    @EnvironmentObject private var cast: CastController

    @State private var searchText = ""
    @State private var showPhotoPicker = false
    @State private var showDocumentPicker = false
    @State private var showURLImport = false
    @State private var playingItem: VideoItem?
    @State private var remotePlayback: RemotePlayback?
    @State private var castItem: VideoItem?
    @State private var renameItem: VideoItem?
    @State private var renameText = ""
    @State private var deleteItem: VideoItem?
    @State private var subtitleItem: VideoItem?
    @State private var shareItem: ShareItem?

    private var visibleVideos: [VideoItem] {
        var result = store.videos
        if !searchText.isEmpty {
            result = result.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
        }
        switch settings.sortOrder {
        case .nieuwste: result.sort { $0.dateAdded > $1.dateAdded }
        case .oudste: result.sort { $0.dateAdded < $1.dateAdded }
        case .titel: result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .titelOmgekeerd: result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        case .duur: result.sort { $0.duration > $1.duration }
        case .duurKortste: result.sort { $0.duration < $1.duration }
        case .grootte: result.sort { $0.fileSize > $1.fileSize }
        case .grootteKleinste: result.sort { $0.fileSize < $1.fileSize }
        }
        return result
    }

    private var continueWatching: [VideoItem] {
        store.videos.filter { $0.isStarted }
            .sorted { $0.dateAdded > $1.dateAdded }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBar
                Group {
                    if store.videos.isEmpty {
                        emptyState
                    } else {
                        libraryContent
                    }
                }
            }
            .navigationBarHidden(true)
            .safeAreaInset(edge: .bottom) {
                bottomSearchBar
            }
            .overlay {
                if store.isImporting {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                        Text(store.importStatus ?? "Importeren…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.15), radius: 12)
                }
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoVideoPicker { staged in
                    Task { await store.importStagedFiles(staged) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showDocumentPicker) {
                DocumentVideoPicker { staged in
                    Task { await store.importStagedFiles(staged) }
                }
                .ignoresSafeArea()
            }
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
            .sheet(item: $subtitleItem) { item in
                SubtitlePicker { url in
                    if let url = url {
                        store.attachSubtitle(stagedURL: url, to: item)
                    }
                }
                .ignoresSafeArea()
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url])
            }
            .sheet(item: $castItem) { item in
                CastSheetView(item: item)
            }
            .fullScreenCover(item: $playingItem) { item in
                PlayerView(engine: engine)
                    .onAppear {
                        engine.configure(settings: settings)
                        engine.start(item: item, playlist: visibleVideos)
                    }
            }
            .fullScreenCover(item: $remotePlayback) { remote in
                PlayerView(engine: engine)
                    .onAppear {
                        engine.configure(settings: settings)
                        engine.startRemote(url: remote.url, title: remote.title)
                    }
            }
            .alert("Importeren", isPresented: Binding<Bool>(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("Oké", role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
            .alert("Hernoemen", isPresented: Binding<Bool>(
                get: { renameItem != nil },
                set: { if !$0 { renameItem = nil } }
            )) {
                TextField("Titel", text: $renameText)
                Button("Annuleer", role: .cancel) { renameItem = nil }
                Button("Bewaar") {
                    if let item = renameItem {
                        store.rename(item, to: renameText)
                    }
                    renameItem = nil
                }
            }
            .confirmationDialog(
                "Video verwijderen?",
                isPresented: Binding<Bool>(
                    get: { deleteItem != nil },
                    set: { if !$0 { deleteItem = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Verwijder", role: .destructive) {
                    if let item = deleteItem {
                        store.delete(item)
                    }
                    deleteItem = nil
                }
                Button("Annuleer", role: .cancel) { deleteItem = nil }
            } message: {
                Text(deleteItem.map { "\"\($0.title)\" wordt uit de app verwijderd. Het origineel in Foto's of Bestanden blijft bestaan." } ?? "")
            }
        }
    }

    // MARK: - Kopbalk met glazen pillen

    private var headerBar: some View {
        HStack(spacing: 12) {
            // Links: instellingen + speler (verder kijken)
            HStack(spacing: 20) {
                Button {
                    selectedTab = 1
                } label: {
                    Image(systemName: "gearshape")
                        .font(.title3)
                }
                Button {
                    if let item = continueWatching.first ?? visibleVideos.first {
                        playingItem = item
                    }
                } label: {
                    Image(systemName: "play.rectangle")
                        .font(.title3)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))

            Spacer()
            Text("Library")
                .font(.title3.bold())
            Spacer()

            // Rechts: importeren + meer
            HStack(spacing: 20) {
                Menu {
                    Button {
                        showPhotoPicker = true
                    } label: {
                        Label("Import from Photos", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        showDocumentPicker = true
                    } label: {
                        Label("Import from Files", systemImage: "folder")
                    }
                    Button {
                        showURLImport = true
                    } label: {
                        Label("Video via URL", systemImage: "link")
                    }
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.title3)
                }
                Menu {
                    Picker("Sort", selection: $settings.sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Text(order.label).tag(order)
                        }
                    }
                    Divider()
                    Button {
                        settings.gridMode.toggle()
                    } label: {
                        Label(settings.gridMode ? "List View" : "Grid View",
                              systemImage: settings.gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    // MARK: - Glazen zoekbalk onderaan + URL-knop

    private var bottomSearchBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)

            Button {
                showURLImport = true
            } label: {
                Image(systemName: "link")
                    .font(.title3.weight(.semibold))
                    .frame(width: 52, height: 52)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: - Lege staat

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "play.rectangle.on.rectangle")
                .font(.system(size: 64))
                .foregroundStyle(settings.accent.color)
            Text("Nog geen video's")
                .font(.title2.bold())
            Text("Importeer video's uit Foto's of Bestanden, of voeg er een toe via een link.\nZe blijven veilig in deze app staan en je kunt ze ook naar je smart tv streamen.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            VStack(spacing: 12) {
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Import from Photos", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showDocumentPicker = true
                } label: {
                    Label("Import from Files", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)

                Button {
                    showURLImport = true
                } label: {
                    Label("Video via URL", systemImage: "link")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bibliotheekinhoud

    private var libraryContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if searchText.isEmpty, !continueWatching.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Continue Watching")
                            .font(.title3.bold())
                            .padding(.horizontal, 16)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(continueWatching) { item in
                                    continueCard(item)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }

                if visibleVideos.isEmpty {
                    Text("Geen video's gevonden voor \"\(searchText)\".")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if settings.gridMode {
                    // Vast 2-koloms raster met grote miniaturen.
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 14),
                                  GridItem(.flexible(), spacing: 14)],
                        spacing: 20
                    ) {
                        ForEach(visibleVideos) { item in
                            gridCard(item)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleVideos) { item in
                            listRow(item)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 8)
            .padding(.bottom, 24)
        }
    }

    // MARK: - Kaarten

    /// Miniatuur in een donker kader; staande video's blijven volledig zichtbaar.
    private func thumbnailView(for item: VideoItem, cornerRadius: CGFloat) -> some View {
        ZStack {
            Color.black.opacity(0.85)
            if let image = UIImage(contentsOfFile: store.thumbnailURL(for: item).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "play.fill")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.9))
            }
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }

    private func gridCard(_ item: VideoItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                thumbnailView(for: item, cornerRadius: 18)
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)

                if item.isStarted {
                    VStack(spacing: 0) {
                        HStack {
                            Spacer()
                            Text(item.remainingText)
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.6), radius: 3)
                                .padding(.trailing, 10)
                                .padding(.bottom, 6)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(Color.white.opacity(0.25))
                                Rectangle()
                                    .fill(settings.accent.color)
                                    .frame(width: geo.size.width * item.progressFraction)
                            }
                        }
                        .frame(height: 3)
                    }
                }
            }

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text("\(Format.duration(item.duration))   \(Format.fileSize(item.fileSize))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { playingItem = item }
        .contextMenu { itemMenu(item) }
    }

    private func listRow(_ item: VideoItem) -> some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                thumbnailView(for: item, cornerRadius: 10)
                    .frame(width: 112, height: 72)
                if item.isStarted {
                    Text(item.remainingText)
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .padding(5)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text("\(Format.duration(item.duration)) · \(Format.fileSize(item.fileSize))\(item.resolutionText.map { " · \($0)" } ?? "") · \(Format.date(item.dateAdded))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if item.isStarted {
                    ProgressView(value: item.progressFraction)
                        .tint(settings.accent.color)
                }
            }
            Spacer()
            Menu {
                itemMenu(item)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .contentShape(Rectangle())
        .onTapGesture { playingItem = item }
        .contextMenu { itemMenu(item) }
    }

    private func continueCard(_ item: VideoItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                thumbnailView(for: item, cornerRadius: 16)
                    .frame(width: 220, height: 140)
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 4)
                    ProgressView(value: item.progressFraction)
                        .tint(settings.accent.color)
                }
                .padding(10)
            }
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(width: 220, alignment: .leading)
            Text(item.remainingText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { playingItem = item }
        .contextMenu { itemMenu(item) }
    }

    @ViewBuilder
    private func itemMenu(_ item: VideoItem) -> some View {
        Button {
            playingItem = item
        } label: {
            Label("Play", systemImage: "play.fill")
        }
        Button {
            castItem = item
        } label: {
            Label("Play on Smart TV", systemImage: "tv")
        }
        Button {
            renameText = item.title
            renameItem = item
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        if item.subtitleFileName == nil {
            Button {
                subtitleItem = item
            } label: {
                Label("Import Subtitles (.srt)", systemImage: "captions.bubble")
            }
        } else {
            Button(role: .destructive) {
                store.removeSubtitle(from: item)
            } label: {
                Label("Remove Subtitle", systemImage: "captions.bubble")
            }
        }
        Button {
            shareItem = ShareItem(url: store.videoURL(for: item))
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }
        Button(role: .destructive) {
            deleteItem = item
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

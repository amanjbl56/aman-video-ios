import SwiftUI
import UIKit

/// Meerdere video's tegelijk delen (selectiemodus).
private struct BulkShareItem: Identifiable {
    var id = UUID()
    var urls: [URL]
}

struct LibraryView: View {
    @Binding var selectedTab: Int

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var engine: PlayerEngine
    @EnvironmentObject private var cast: CastController

    @State private var searchText = ""
    /// Huidige map; nil = Library (root, waar de mappen staan).
    @State private var currentFolderID: UUID?
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []

    @State private var showPhotoPicker = false
    @State private var showDocumentPicker = false
    @State private var showURLImport = false
    @State private var showWiFiTransfer = false
    @State private var playingItem: VideoItem?
    @State private var remotePlayback: RemotePlayback?
    @State private var castItem: VideoItem?
    @State private var renameItem: VideoItem?
    @State private var renameText = ""
    @State private var deleteItem: VideoItem?
    @State private var subtitleItem: VideoItem?
    @State private var shareItem: ShareItem?
    @State private var bulkShareItem: BulkShareItem?
    @State private var showBulkDelete = false

    @State private var showCreateFolder = false
    @State private var newFolderName = ""
    @State private var renameFolderTarget: VideoFolder?
    @State private var renameFolderText = ""
    @State private var deleteFolderTarget: VideoFolder?

    private var currentFolder: VideoFolder? {
        store.folder(withID: currentFolderID)
    }

    private var isInFolder: Bool { currentFolderID != nil }

    /// Mappen staan alleen in de Library (root) en volgen de zoektekst.
    private var visibleFolders: [VideoFolder] {
        guard !isInFolder else { return [] }
        var result = store.folders
        if !searchText.isEmpty {
            result = result.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        }
        return result.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Video's in de huidige map, gefilterd op zoektekst en gesorteerd.
    private var visibleVideos: [VideoItem] {
        var result = store.videos(in: currentFolderID)
        if !searchText.isEmpty {
            result = result.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
        }
        return sortedVideos(result)
    }

    private func sortedVideos(_ videos: [VideoItem]) -> [VideoItem] {
        var result = videos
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

    /// Afspeellijst voor een video: de zichtbare lijst als hij daarin
    /// staat, anders alle video's uit zijn eigen map (bv. via
    /// Continue Watching vanuit de Library).
    private func playlist(for item: VideoItem) -> [VideoItem] {
        if visibleVideos.contains(where: { $0.id == item.id }) {
            return visibleVideos
        }
        return sortedVideos(store.videos(in: item.folderID))
    }

    private var allVisibleSelected: Bool {
        !visibleVideos.isEmpty && visibleVideos.allSatisfy { selectedIDs.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBar
                if isSelecting {
                    selectionHeader
                }
                Group {
                    if store.videos.isEmpty && store.folders.isEmpty && !isInFolder {
                        emptyState
                    } else {
                        libraryContent
                    }
                }
            }
            .navigationBarHidden(true)
            // Zoekbalk (of selectie-onderbalk) reserveert echte ruimte,
            // zodat inhoud er nooit onder verdwijnt.
            .safeAreaInset(edge: .bottom) {
                if isSelecting {
                    selectionBar
                } else {
                    bottomSearchBar
                }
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
                let folderID = currentFolderID
                PhotoVideoPicker { staged in
                    Task { await store.importStagedFiles(staged, folderID: folderID) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showDocumentPicker) {
                let folderID = currentFolderID
                DocumentVideoPicker { staged in
                    Task { await store.importStagedFiles(staged, folderID: folderID) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showWiFiTransfer) {
                WiFiTransferView(store: store, folderID: currentFolderID)
            }
            .sheet(isPresented: $showURLImport) {
                let folderID = currentFolderID
                URLImportView(
                    onStream: { url in
                        remotePlayback = RemotePlayback(url: url, title: url.lastPathComponent)
                    },
                    onDownload: { url in
                        Task { await store.downloadVideo(from: url, folderID: folderID) }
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
            .sheet(item: $bulkShareItem) { item in
                ShareSheet(items: item.urls)
            }
            .sheet(item: $castItem) { item in
                CastSheetView(item: item)
            }
            .fullScreenCover(item: $playingItem) { item in
                PlayerView(engine: engine)
                    .onAppear {
                        engine.configure(settings: settings)
                        engine.start(item: item, playlist: playlist(for: item))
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
            .alert("Rename", isPresented: Binding<Bool>(
                get: { renameItem != nil },
                set: { if !$0 { renameItem = nil } }
            )) {
                TextField("Title", text: $renameText)
                Button("Cancel", role: .cancel) { renameItem = nil }
                Button("Save") {
                    if let item = renameItem {
                        store.rename(item, to: renameText)
                    }
                    renameItem = nil
                }
            }
            .alert("Create Folder", isPresented: $showCreateFolder) {
                TextField("Folder name", text: $newFolderName)
                Button("Cancel", role: .cancel) { newFolderName = "" }
                Button("Create") {
                    store.createFolder(name: newFolderName)
                    newFolderName = ""
                    // De nieuwe map staat in de Library; ga daarheen zodat
                    // hij meteen zichtbaar is.
                    currentFolderID = nil
                }
            }
            .alert("Rename Folder", isPresented: Binding<Bool>(
                get: { renameFolderTarget != nil },
                set: { if !$0 { renameFolderTarget = nil } }
            )) {
                TextField("Folder name", text: $renameFolderText)
                Button("Cancel", role: .cancel) { renameFolderTarget = nil }
                Button("Save") {
                    if let folder = renameFolderTarget {
                        store.renameFolder(folder, to: renameFolderText)
                    }
                    renameFolderTarget = nil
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
                        selectedIDs.remove(item.id)
                    }
                    deleteItem = nil
                }
                Button("Annuleer", role: .cancel) { deleteItem = nil }
            } message: {
                Text(deleteItem.map { "\"\($0.title)\" wordt uit de app verwijderd. Het origineel in Foto's of Bestanden blijft bestaan." } ?? "")
            }
            .confirmationDialog(
                deleteFolderTarget.map { "Delete folder \"\($0.name)\"?" } ?? "Delete folder?",
                isPresented: Binding<Bool>(
                    get: { deleteFolderTarget != nil },
                    set: { if !$0 { deleteFolderTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Folder, Keep Videos") {
                    if let folder = deleteFolderTarget {
                        store.deleteFolder(folder, deleteVideos: false)
                    }
                    deleteFolderTarget = nil
                }
                Button("Delete Folder and Videos", role: .destructive) {
                    if let folder = deleteFolderTarget {
                        store.deleteFolder(folder, deleteVideos: true)
                    }
                    deleteFolderTarget = nil
                }
                Button("Cancel", role: .cancel) { deleteFolderTarget = nil }
            } message: {
                Text("Keep Videos moves them back to the Library. Delete Folder and Videos removes them from the app.")
            }
            .confirmationDialog(
                selectedIDs.count == 1
                    ? "Delete 1 video?"
                    : "Delete \(selectedIDs.count) videos?",
                isPresented: $showBulkDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    store.delete(ids: selectedIDs)
                    endSelecting()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The selected videos are removed from the app. Originals in Photos or Files stay untouched.")
            }
            .onChange(of: store.folders) { _, folders in
                // Huidige map verdwenen (verwijderd): terug naar Library.
                if let currentFolderID = currentFolderID,
                   !folders.contains(where: { $0.id == currentFolderID }) {
                    self.currentFolderID = nil
                    endSelecting()
                }
            }
            .onChange(of: store.videos) { _, videos in
                let known = Set(videos.map { $0.id })
                selectedIDs = selectedIDs.intersection(known)
            }
        }
    }

    // MARK: - Selectiemodus

    private func startSelecting() {
        selectedIDs = []
        isSelecting = true
    }

    private func endSelecting() {
        isSelecting = false
        selectedIDs = []
    }

    private func toggleSelection(_ item: VideoItem) {
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
        Haptics.tap(enabled: settings.haptics)
    }

    private var selectionHeader: some View {
        HStack {
            Button(allVisibleSelected ? "Deselect All" : "Select All") {
                if allVisibleSelected {
                    selectedIDs.subtract(visibleVideos.map { $0.id })
                } else {
                    selectedIDs.formUnion(visibleVideos.map { $0.id })
                }
            }
            .font(.subheadline.weight(.semibold))
            .disabled(visibleVideos.isEmpty)
            Spacer()
            Text(selectedIDs.isEmpty
                 ? "Select Videos"
                 : "\(selectedIDs.count) Selected")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    /// Glazen onderbalk in selectiemodus: Move / Delete / Share + Cancel.
    private var selectionBar: some View {
        HStack(spacing: 4) {
            Menu {
                moveDestinationButtons { folderID in
                    store.moveVideos(ids: selectedIDs, to: folderID)
                    endSelecting()
                }
            } label: {
                selectionBarLabel("Move", systemImage: "folder")
            }
            .disabled(selectedIDs.isEmpty)

            Button(role: .destructive) {
                showBulkDelete = true
            } label: {
                selectionBarLabel("Delete", systemImage: "trash")
            }
            .disabled(selectedIDs.isEmpty)

            Button {
                let urls = store.videos
                    .filter { selectedIDs.contains($0.id) }
                    .map { store.videoURL(for: $0) }
                if !urls.isEmpty {
                    bulkShareItem = BulkShareItem(urls: urls)
                }
            } label: {
                selectionBarLabel("Share", systemImage: "square.and.arrow.up")
            }
            .disabled(selectedIDs.isEmpty)

            Divider()
                .frame(height: 28)

            Button {
                endSelecting()
            } label: {
                selectionBarLabel("Cancel", systemImage: "xmark")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func selectionBarLabel(_ title: String, systemImage: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
            Text(title)
                .font(.caption2.weight(.medium))
        }
        .frame(minWidth: 58)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    /// Bestemmingen voor verplaatsen: Library (root) + alle mappen.
    @ViewBuilder
    private func moveDestinationButtons(action: @escaping (UUID?) -> Void) -> some View {
        Button {
            action(nil)
        } label: {
            Label("Library", systemImage: "play.rectangle.on.rectangle")
        }
        if !store.folders.isEmpty {
            Divider()
            ForEach(store.folders) { folder in
                Button {
                    action(folder.id)
                } label: {
                    Label(folder.name, systemImage: "folder")
                }
            }
        }
    }

    // MARK: - Kopbalk met glazen pillen

    /// Eén knop in een pil: vaste maat zodat beide pillen even hoog en
    /// netjes uitgelijnd zijn.
    private func pillIcon(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 19, weight: .semibold))
            .frame(width: 46, height: 44)
            .contentShape(Rectangle())
    }

    private func glassPill<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 2) {
            content()
        }
        .padding(.horizontal, 6)
        .frame(height: 44)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            // Links: instellingen + speler (verder kijken). In een map
            // komt er een terug-knop bij en valt de speler-knop weg,
            // zodat de mapnaam genoeg ruimte houdt.
            glassPill {
                if isInFolder {
                    Button {
                        endSelecting()
                        currentFolderID = nil
                        searchText = ""
                    } label: {
                        pillIcon("chevron.left")
                    }
                    .accessibilityLabel("Back to Library")
                }
                Button {
                    selectedTab = 1
                } label: {
                    pillIcon("gearshape")
                }
                .accessibilityLabel("Settings")
                if !isInFolder {
                    Button {
                        if let item = continueWatching.first ?? visibleVideos.first {
                            playingItem = item
                        }
                    } label: {
                        pillIcon("play.rectangle")
                    }
                    .disabled(continueWatching.isEmpty && visibleVideos.isEmpty)
                    .accessibilityLabel("Player")
                }
            }

            Spacer(minLength: 4)
            Text(currentFolder?.name ?? "Library")
                .font(.title3.bold())
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)

            // Rechts: importeren + meer (⋯)
            glassPill {
                importMenu
                moreMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var importMenu: some View {
        Menu {
            Button {
                showDocumentPicker = true
            } label: {
                Label("Import from Files", systemImage: "folder")
            }
            Button {
                showPhotoPicker = true
            } label: {
                Label("Import from Photos", systemImage: "photo.on.rectangle")
            }
            Button {
                showWiFiTransfer = true
            } label: {
                Label("Enable Wi-Fi Transfer", systemImage: "wifi")
            }
            Button {
                showURLImport = true
            } label: {
                Label("Video via URL", systemImage: "link")
            }
        } label: {
            pillIcon("square.and.arrow.down")
        }
        .accessibilityLabel("Import")
    }

    private var moreMenu: some View {
        Menu {
            Button {
                startSelecting()
            } label: {
                Label("Select", systemImage: "checkmark.circle")
            }
            Button {
                newFolderName = ""
                showCreateFolder = true
            } label: {
                Label("Create Folder", systemImage: "folder.badge.plus")
            }
            Divider()
            Picker("View", selection: $settings.gridMode) {
                Label("Grid", systemImage: "square.grid.2x2").tag(true)
                Label("List", systemImage: "list.bullet").tag(false)
            }
            .pickerStyle(.inline)
            Divider()
            ForEach(SortOrder.fieldOptions) { option in
                Menu {
                    Picker(option.field, selection: $settings.sortOrder) {
                        Text("Ascending").tag(option.ascending)
                        Text("Descending").tag(option.descending)
                    }
                    .pickerStyle(.inline)
                } label: {
                    if settings.sortOrder.fieldLabel == option.field {
                        Label("\(option.field) · \(settings.sortOrder.directionLabel)",
                              systemImage: "checkmark")
                    } else {
                        Text(option.field)
                    }
                }
            }
        } label: {
            pillIcon("ellipsis")
        }
        .accessibilityLabel("More")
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
                    .submitLabel(.search)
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
            .frame(height: 52)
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
            .accessibilityLabel("Video via URL")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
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
                    showDocumentPicker = true
                } label: {
                    Label("Import from Files", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Import from Photos", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)

                Button {
                    showWiFiTransfer = true
                } label: {
                    Label("Enable Wi-Fi Transfer", systemImage: "wifi")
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
                if !isInFolder, !isSelecting, searchText.isEmpty, !continueWatching.isEmpty {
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

                if visibleFolders.isEmpty && visibleVideos.isEmpty {
                    emptyFolderOrSearchMessage
                } else if settings.gridMode {
                    // Vast 2-koloms raster: eerst mappen (alleen root),
                    // daarna video's, met grote miniaturen.
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 14),
                                  GridItem(.flexible(), spacing: 14)],
                        spacing: 20
                    ) {
                        ForEach(visibleFolders) { folder in
                            folderGridCell(folder)
                        }
                        ForEach(visibleVideos) { item in
                            gridCard(item)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(visibleFolders) { folder in
                            folderListRow(folder)
                        }
                        ForEach(visibleVideos) { item in
                            listRow(item)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 8)
            // Extra ruimte onderaan zodat het laatste item volledig
            // zichtbaar is boven de glazen zoek-/selectiebalk.
            .padding(.bottom, 104)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var emptyFolderOrSearchMessage: some View {
        VStack(spacing: 10) {
            Image(systemName: searchText.isEmpty ? "folder" : "magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(emptyMessageText)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private var emptyMessageText: String {
        if !searchText.isEmpty {
            return "Geen video's gevonden voor \"\(searchText)\"."
        }
        if isInFolder {
            return "Deze map is nog leeg.\nImporteer video's met de importknop hierboven; ze komen meteen in deze map."
        }
        return "Geen video's hier."
    }

    // MARK: - Mappen

    private func folderStatsText(_ folder: VideoFolder) -> String {
        let stats = store.folderStats(for: folder.id)
        let countText = stats.count == 1 ? "1 video" : "\(stats.count) videos"
        return "\(countText) · \(Format.fileSize(stats.totalSize))"
    }

    private func openFolder(_ folder: VideoFolder) {
        guard !isSelecting else { return }
        currentFolderID = folder.id
        searchText = ""
        Haptics.tap(enabled: settings.haptics)
    }

    private func folderListRow(_ folder: VideoFolder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.system(size: 30))
                .foregroundStyle(settings.accent.color)
                .frame(width: 112, height: 72)
                .background(Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(folder.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(folderStatsText(folder))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                folderMenu(folder)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .contentShape(Rectangle())
        .onTapGesture { openFolder(folder) }
        .contextMenu { folderMenu(folder) }
    }

    private func folderGridCell(_ folder: VideoFolder) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                Color(.secondarySystemBackground)
                Image(systemName: "folder.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(settings.accent.color)
            }
            .aspectRatio(4.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 18))

            Text(folder.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(folderStatsText(folder))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { openFolder(folder) }
        .contextMenu { folderMenu(folder) }
    }

    @ViewBuilder
    private func folderMenu(_ folder: VideoFolder) -> some View {
        Button {
            openFolder(folder)
        } label: {
            Label("Open", systemImage: "folder")
        }
        Button {
            renameFolderText = folder.name
            renameFolderTarget = folder
        } label: {
            Label("Rename Folder", systemImage: "pencil")
        }
        Button(role: .destructive) {
            deleteFolderTarget = folder
        } label: {
            Label("Delete Folder", systemImage: "trash")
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

    /// Vinkje in selectiemodus (linksboven op de miniatuur / in de rij).
    private func selectionBadge(for item: VideoItem, padding: CGFloat = 8) -> some View {
        let selected = selectedIDs.contains(item.id)
        return Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title2)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, selected ? settings.accent.color : Color.black.opacity(0.35))
            .shadow(color: .black.opacity(0.35), radius: 3)
            .padding(padding)
    }

    private func tapVideo(_ item: VideoItem) {
        if isSelecting {
            toggleSelection(item)
        } else {
            playingItem = item
        }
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

                if isSelecting {
                    VStack {
                        HStack {
                            selectionBadge(for: item)
                            Spacer()
                        }
                        Spacer()
                    }
                }
            }
            .overlay {
                if isSelecting && selectedIDs.contains(item.id) {
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(settings.accent.color, lineWidth: 3)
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
        .onTapGesture { tapVideo(item) }
        .contextMenu {
            if !isSelecting {
                itemMenu(item)
            }
        }
    }

    private func listRow(_ item: VideoItem) -> some View {
        HStack(spacing: 12) {
            if isSelecting {
                selectionBadge(for: item, padding: 0)
            }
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
            if !isSelecting {
                Menu {
                    itemMenu(item)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
        .overlay {
            if isSelecting && selectedIDs.contains(item.id) {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(settings.accent.color, lineWidth: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { tapVideo(item) }
        .contextMenu {
            if !isSelecting {
                itemMenu(item)
            }
        }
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
        Menu {
            moveDestinationButtons { folderID in
                store.moveVideos(ids: [item.id], to: folderID)
            }
        } label: {
            Label("Move to Folder", systemImage: "folder")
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

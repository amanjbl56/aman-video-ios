import SwiftUI
import UIKit

/// Video toevoegen via URL: direct streamen of downloaden naar de bibliotheek.
struct URLImportView: View {
    var onStream: (URL) -> Void
    var onDownload: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var errorText: String?

    private var parsedURL: URL? {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else { return nil }
        return url
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://voorbeeld.nl/video.mp4", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        if let clipboard = UIPasteboard.general.string {
                            urlText = clipboard
                        }
                    } label: {
                        Label("Plak link", systemImage: "doc.on.clipboard")
                    }
                } header: {
                    Text("Link naar video")
                } footer: {
                    Text("Plak een directe link naar een videobestand (bijvoorbeeld eindigend op .mp4, .mov of .m3u8). Links naar webpagina's zoals YouTube werken niet.")
                }

                if let errorText = errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        guard let url = parsedURL else {
                            errorText = "Dit is geen geldige link. Controleer de URL en probeer het opnieuw."
                            return
                        }
                        dismiss()
                        onStream(url)
                    } label: {
                        Label("Nu streamen", systemImage: "play.circle.fill")
                    }
                    Button {
                        guard let url = parsedURL else {
                            errorText = "Dit is geen geldige link. Controleer de URL en probeer het opnieuw."
                            return
                        }
                        dismiss()
                        onDownload(url)
                    } label: {
                        Label("Downloaden naar bibliotheek", systemImage: "arrow.down.circle.fill")
                    }
                }
            }
            .navigationTitle("URL")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sluit") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct RemotePlayback: Identifiable {
    var id = UUID()
    var url: URL
    var title: String
}

import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import AVKit

// MARK: - Importeren uit Foto's (PHPicker, alleen video's, meerdere tegelijk)

struct PhotoVideoPicker: UIViewControllerRepresentable {
    var onFinish: ([(url: URL, title: String)]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .videos
        config.selectionLimit = 0 // onbeperkt
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onFinish: ([(url: URL, title: String)]) -> Void

        init(onFinish: @escaping ([(url: URL, title: String)]) -> Void) {
            self.onFinish = onFinish
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                onFinish([])
                return
            }
            let group = DispatchGroup()
            let lock = NSLock()
            var staged: [(url: URL, title: String)] = []

            for result in results {
                let provider = result.itemProvider
                let suggestedName = provider.suggestedName ?? "Video"
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
                    defer { group.leave() }
                    guard let url = url else { return }
                    // Het tijdelijke bestand verdwijnt na deze callback: meteen kopiëren.
                    let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
                    let staging = FileManager.default.temporaryDirectory
                        .appendingPathComponent("import-\(UUID().uuidString).\(ext)")
                    do {
                        try FileManager.default.copyItem(at: url, to: staging)
                        lock.lock()
                        staged.append((url: staging, title: suggestedName))
                        lock.unlock()
                    } catch {
                        // Mislukte kopie wordt stil overgeslagen.
                    }
                }
            }

            group.notify(queue: .main) { [onFinish] in
                onFinish(staged)
            }
        }
    }
}

// MARK: - Importeren uit Bestanden (UIDocumentPicker, meerdere tegelijk)

struct DocumentVideoPicker: UIViewControllerRepresentable {
    var onFinish: ([(url: URL, title: String)]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        // Ook niet-ondersteunde formaten selecteerbaar maken, zodat de app
        // daarna eerlijk kan uitleggen dat iOS ze niet kan afspelen.
        for ext in ["mkv", "avi", "webm", "wmv", "flv", "mpg", "mpeg", "m4v", "3gp", "ts", "m2ts"] {
            if let type = UTType(filenameExtension: ext) {
                types.append(type)
            }
        }
        // asCopy: true = iOS maakt zelf een kopie in de sandbox van de app
        // (inclusief security-scoped toegang), dus geen losse rechten nodig.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: ([(url: URL, title: String)]) -> Void

        init(onFinish: @escaping ([(url: URL, title: String)]) -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            let staged = urls.map { url in
                (url: url, title: url.deletingPathExtension().lastPathComponent)
            }
            onFinish(staged)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish([])
        }
    }
}

// MARK: - Ondertitel (.srt) kiezen uit Bestanden

struct SubtitlePicker: UIViewControllerRepresentable {
    var onFinish: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        var types: [UTType] = [.plainText, .text]
        if let srt = UTType(filenameExtension: "srt") {
            types.insert(srt, at: 0)
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: (URL?) -> Void

        init(onFinish: @escaping (URL?) -> Void) {
            self.onFinish = onFinish
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish(nil)
        }
    }
}

// MARK: - Delen (share sheet)

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ShareItem: Identifiable {
    var id = UUID()
    var url: URL
}

// MARK: - AirPlay-knop (smart tv / Apple TV)

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor.systemBlue
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

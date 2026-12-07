import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Document picker

struct DocumentPicker: UIViewControllerRepresentable {
    enum Mode {
        case folder
        case files

        /// Every type the app can decode, spelled out. `.audio` alone is not
        /// enough: FLAC/OGG arrive as third-party or untyped documents and the
        /// picker greys them out unless the concrete type is listed too.
        static var audioTypes: [UTType] {
            var types: [UTType] = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
            for ext in ["flac", "oga", "ogg", "opus", "m4a", "alac", "aif", "aifc", "caf", "wave", "mp4"] {
                if let type = UTType(filenameExtension: ext) { types.append(type) }
            }
            // Last resort so a provider that tags a file as plain data still lets
            // the user reach it; ImportEngine filters by extension afterwards.
            types.append(.data)
            var seen = Set<String>()
            return types.filter { seen.insert($0.identifier).inserted }
        }

        var contentTypes: [UTType] {
            switch self {
            case .folder: return [.folder]
            case .files: return Self.audioTypes
            }
        }

        var allowsMultiple: Bool {
            switch self {
            case .folder: return false
            case .files: return true
            }
        }
    }

    var mode: Mode
    var onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // `asCopy: true` is the whole fix for "import did nothing": without it the
        // URLs are security-scoped references that iOS revokes as soon as the
        // picker closes, so tag reads and playback fail later. A copy lives in our
        // container and LibraryStore moves it into Documents/Music.
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: mode.contentTypes,
            asCopy: true
        )
        picker.allowsMultipleSelection = mode.allowsMultiple
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void
        private var didPick = false

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !didPick else { return }
            didPick = true
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            didPick = true
        }
    }
}

// MARK: - Import menu

struct ImportButtons: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var picker: DocumentPicker.Mode?

    var body: some View {
        Menu {
            Button {
                picker = .folder
            } label: {
                Label("Impor Folder", systemImage: "folder.badge.plus")
            }
            Button {
                picker = .files
            } label: {
                Label("Impor File Audio", systemImage: "doc.badge.plus")
            }
            if let source = library.sources.first {
                Divider()
                Text("Sumber: \(library.sources.count) lokasi")
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.white.opacity(0.10), in: Circle())
        }
        .sheet(item: $picker) { mode in
            DocumentPicker(mode: mode) { urls in
                picker = nil
                handle(urls, mode: mode)
            }
            .ignoresSafeArea()
        }
    }

    private func handle(_ urls: [URL], mode: DocumentPicker.Mode) {
        guard !urls.isEmpty else { return }
        switch mode {
        case .files:
            library.importFiles(at: urls)
        case .folder:
            for url in urls {
                library.importFolder(at: url)
            }
        }
    }
}

extension DocumentPicker.Mode: Identifiable {
    var id: String {
        switch self {
        case .folder: return "folder"
        case .files: return "files"
        }
    }
}

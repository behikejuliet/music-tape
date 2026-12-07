import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Document picker

struct DocumentPicker: UIViewControllerRepresentable {
    enum Mode {
        case folder
        case files(Int)

        var contentTypes: [UTType] {
            switch self {
            case .folder:
                return [.folder]
            case .files:
                // `.data` keeps FLAC/OGG pickable even when a third-party app
                // tags them awkwardly; ImportEngine filters by extension.
                return [.audio, .data]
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
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: mode.contentTypes,
            asCopy: false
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
                picker = .files(0)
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

import SwiftUI
import UniformTypeIdentifiers

private struct SavedLyrics: Codable {
    var text: String
    var isLRC: Bool
}

struct LyricsView: View {
    @EnvironmentObject private var player: PlaybackController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let track: Track

    @State private var parsed: ParsedLyrics?
    @State private var importing = false
    @State private var error: String?
    @State private var offset: Double = 0

    private var key: String { "musictape.lyrics.offset.\(track.id.uuidString)" }
    private var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MusicTape/Lyrics", isDirectory: true)
            .appendingPathComponent(track.id.uuidString + ".json")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Lirik").font(.title.bold())
                    Text(track.title + " · " + track.artist).font(.subheadline).foregroundStyle(AM.secondary).lineLimit(1)
                }
                Spacer()
                Button("Tutup") { dismiss() }
            }
            HStack {
                Button(parsed == nil ? "Impor lirik" : "Ganti lirik") { importing = true }
                Spacer()
                if parsed?.isSynchronized == true {
                    Text(String(format: "%+.1f dtk", offset)).monospacedDigit()
                    Button("−") { changeOffset(-0.1) }.accessibilityLabel("Majukan lirik 0,1 detik")
                    Button("+") { changeOffset(0.1) }.accessibilityLabel("Tunda lirik 0,1 detik")
                }
            }.font(.subheadline)

            if let error {
                Text(error).foregroundStyle(AM.secondary)
            }
            if let parsed, !parsed.lines.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.2)) { _ in
                    let active = player.current?.id == track.id ? parsed.activeIndex(at: player.elapsed, userOffset: offset) : nil
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 20) {
                                ForEach(Array(parsed.lines.indices), id: \.self) { index in
                                    let line = parsed.lines[index]
                                    Button {
                                        if let time = line.time, player.current?.id == track.id {
                                            player.seek(to: max(0, time + parsed.offset + offset))
                                        }
                                    } label: {
                                        Text(line.text)
                                            .font(.system(size: 24, weight: .bold))
                                            .foregroundStyle(active == index || !parsed.isSynchronized ? Color.white : Color.white.opacity(0.45))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .disabled(line.time == nil || player.current?.id != track.id)
                                    .id(index)
                                }
                            }.padding(.vertical, 30)
                        }
                        .onAppear {
                            if let active { proxy.scrollTo(active, anchor: .center) }
                        }
                        .onChange(of: active) { _, value in
                            guard let value else { return }
                            if reduceMotion { proxy.scrollTo(value, anchor: .center) }
                            else { withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(value, anchor: .center) } }
                        }
                    }
                }
            } else if error == nil {
                Text("Belum ada lirik. Impor file .lrc atau .txt untuk lagu ini.")
                    .foregroundStyle(AM.secondary)
                Spacer()
            }
        }
        .padding(AM.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AM.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { load() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { result in
            do {
                let url = try result.get()
                let ext = url.pathExtension.lowercased()
                guard ext == "lrc" || ext == "txt" else { throw LyricsError.unsupported }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                guard data.count <= 2_000_000, let text = String(data: data, encoding: .utf8) else { throw LyricsError.invalid }
                let saved = SavedLyrics(text: text, isLRC: ext == "lrc")
                let result = LyricsParser.parse(text, isLRC: saved.isLRC)
                guard !result.lines.isEmpty else { throw LyricsError.empty }
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(saved).write(to: fileURL, options: .atomic)
                parsed = result
                error = nil
            } catch { self.error = "Lirik gagal dibaca: \(error.localizedDescription)" }
        }
    }

    private func load() {
        offset = UserDefaults.standard.double(forKey: key)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let saved = try JSONDecoder().decode(SavedLyrics.self, from: Data(contentsOf: fileURL))
            let result = LyricsParser.parse(saved.text, isLRC: saved.isLRC)
            guard !result.lines.isEmpty else { throw LyricsError.empty }
            parsed = result
        } catch { self.error = "Lirik tersimpan tidak bisa dibaca. Impor ulang file lirik." }
    }

    private func changeOffset(_ delta: Double) {
        offset = min(30, max(-30, (offset * 10 + delta * 10).rounded() / 10))
        UserDefaults.standard.set(offset, forKey: key)
    }

    private enum LyricsError: LocalizedError {
        case unsupported, invalid, empty
        var errorDescription: String? {
            switch self {
            case .unsupported: return "Pilih file .lrc atau .txt."
            case .invalid: return "Gunakan file UTF-8 maksimal 2 MB."
            case .empty: return "File tidak berisi baris lirik yang dapat dibaca."
            }
        }
    }
}

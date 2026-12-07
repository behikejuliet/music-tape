import SwiftUI
import AVFoundation

// MARK: - Persisted snapshot

private struct LibrarySnapshot: Codable {
    var tracks: [Track] = []
    var sources: [LibrarySource] = []
    var playlists: [Playlist] = []
    var recents: [String] = []
    var version: Int = 2
}

// MARK: - LibraryStore

final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var sources: [LibrarySource] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var recentSearches: [String] = []

    @Published private(set) var isWorking = false
    @Published private(set) var statusLine = ""
    @Published var alert: LibraryAlert?

    struct LibraryAlert: Identifiable {
        let id = UUID()
        var title: String
        var message: String
    }

    private let root: URL
    private let snapshotURL: URL
    /// Everything the user imports is copied here. `asCopy: true` hands us a
    /// temporary file that iOS deletes when the picker session ends, so the
    /// bytes have to live inside our own container before tags are read — this
    /// is what made FLAC imports vanish and the picker look broken.
    private let musicDirectory: URL
    private let defaults = UserDefaults.standard
    private let io = DispatchQueue(label: "dev.zakif.musictape.library", qos: .userInitiated)

    static let managedSourceName = "Music Tape"

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("MusicTape", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        snapshotURL = root.appendingPathComponent("library.json")
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        musicDirectory = documents.appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: musicDirectory, withIntermediateDirectories: true)
        load()
    }

    // MARK: Derived views

    var sortedTracks: [Track] {
        tracks.sorted { lhs, rhs in
            let l = lhs.title.localizedStandardCompare(rhs.title)
            if l == .orderedSame { return lhs.artist < rhs.artist }
            return l == .orderedAscending
        }
    }

    var recentlyAdded: [Track] {
        tracks.sorted { $0.addedAt > $1.addedAt }
    }

    var albums: [AlbumGroup] {
        Dictionary(grouping: tracks) { "\($0.albumArtist)|\($0.album)" }
            .values
            .map { group in
                AlbumGroup(
                    album: group.first?.album ?? "",
                    albumArtist: group.first?.albumArtist ?? "",
                    tracks: group.sorted {
                        ($0.discNumber ?? 1, $0.trackNumber ?? 0) < ($1.discNumber ?? 1, $1.trackNumber ?? 0)
                    }
                )
            }
            .sorted { $0.album.localizedStandardCompare($1.album) == .orderedAscending }
    }

    var artists: [ArtistGroup] {
        Dictionary(grouping: tracks, by: { $0.albumArtist })
            .map { ArtistGroup(name: $0.key, tracks: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var totalDuration: Double { tracks.reduce(0) { $0 + $1.duration } }

    func track(id: UUID) -> Track? { tracks.first { $0.id == id } }

    func tracks(of playlist: Playlist) -> [Track] {
        playlist.trackIDs.compactMap { track(id: $0) }
    }

    func albums(of artist: ArtistGroup) -> [AlbumGroup] {
        albums.filter { $0.albumArtist == artist.name }
    }

    // MARK: Resolve file URLs

    func resolveURL(for track: Track) -> URL? {
        guard let source = sources.first(where: { $0.id == track.sourceID }) else { return nil }
        if let base = resolve(bookmark: source.bookmark) {
            let url = base.appendingPathComponent(track.relativePath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        // Managed imports live in our own Documents/Music; a stale bookmark must
        // never make a perfectly present file unplayable.
        if source.displayName == Self.managedSourceName {
            let url = musicDirectory.appendingPathComponent(track.relativePath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    func resolve(bookmark: Data) -> URL? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        if isStale, let refreshed = try? url.bookmarkData() {
            _ = refreshed
        }
        return url
    }

    // MARK: Import

    /// Folder and multi-file picks take the same path: copy into Documents/Music,
    /// then read tags from the copy. Nothing keeps a reference into the picker's
    /// sandbox, so an import can never half-succeed and leave dead rows behind.
    func importFolder(at url: URL, displayName: String? = nil) {
        importPicked([url], isFolder: true)
    }

    func importFiles(at urls: [URL]) {
        importPicked(urls, isFolder: false)
    }

    private func managedSource() -> LibrarySource {
        if let existing = sources.first(where: { $0.displayName == Self.managedSourceName }) {
            return existing
        }
        let source = LibrarySource(
            id: UUID(),
            bookmark: (try? musicDirectory.bookmarkData()) ?? Data(),
            displayName: Self.managedSourceName,
            isFolder: true,
            addedAt: Date()
        )
        sources.append(source)
        save()
        return source
    }

    private func importPicked(_ urls: [URL], isFolder: Bool) {
        guard !urls.isEmpty else { return }
        let source = managedSource()
        isWorking = true
        statusLine = "Mengimpor…"

        let destination = musicDirectory
        let existing = Set(tracks.map(\.relativePath))

        io.async {
            var added: [Track] = []
            var warnings: [String] = []

            for url in urls {
                let scoped = ScopedAccess(url)
                let candidates = ImportEngine.audioFiles(in: url, isFolder: isFolder)
                if candidates.isEmpty {
                    warnings.append("\(url.lastPathComponent) tidak berisi file audio yang didukung.")
                }
                for candidate in candidates {
                    guard let saved = ImportEngine.adopt(candidate.url, into: destination, relative: candidate.relative) else {
                        warnings.append("Gagal menyalin \(candidate.url.lastPathComponent)")
                        continue
                    }
                    if existing.contains(saved.relative) { continue }
                    if let track = ImportEngine.track(url: saved.url, relative: saved.relative, sourceID: source.id) {
                        added.append(track)
                    } else {
                        warnings.append("Gagal membaca \(candidate.url.lastPathComponent)")
                    }
                }
                withExtendedLifetime(scoped) {}
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.tracks.append(contentsOf: added)
                self.save()
                self.finish(imported: added, warnings: warnings)
            }
        }
    }

    private func finish(imported: [Track], warnings: [String]) {
        isWorking = false
        statusLine = ""
        if imported.isEmpty {
            if !warnings.isEmpty {
                alert = LibraryAlert(title: "Impor gagal", message: warnings.prefix(6).joined(separator: "\n"))
            } else {
                alert = LibraryAlert(
                    title: "Tidak ada audio baru",
                    message: "File yang dipilih sudah ada di perpustakaan (FLAC, WAV, AIFF, MP3, M4A, ALAC, OGG)."
                )
            }
        } else {
            Haptics.success()
            statusLine = imported.count == 1
                ? "1 lagu ditambahkan"
                : "\(imported.count) lagu ditambahkan"
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                if self.statusLine.hasSuffix("ditambahkan") { self.statusLine = "" }
            }
        }
    }

    // MARK: Mutation

    func removeSource(_ source: LibrarySource) {
        tracks.removeAll { $0.sourceID == source.id }
        sources.removeAll { $0.id == source.id }
        for index in playlists.indices {
            let valid = Set(tracks.map(\.id))
            playlists[index].trackIDs.removeAll { !valid.contains($0) }
        }
        save()
    }

    func delete(tracks ids: Set<UUID>) {
        tracks.removeAll { ids.contains($0.id) }
        for index in playlists.indices {
            playlists[index].trackIDs.removeAll { ids.contains($0) }
        }
        save()
    }

    func toggleFavorite(_ track: Track) {
        guard let index = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[index].favorite.toggle()
        save()
    }

    // MARK: Playlists

    @discardableResult
    func createPlaylist(named name: String) -> Playlist {
        let playlist = Playlist(id: UUID(), name: name, trackIDs: [], createdAt: Date())
        playlists.append(playlist)
        save()
        return playlist
    }

    func rename(_ playlist: Playlist, to name: String) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].name = name
        save()
    }

    func delete(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        save()
    }

    func add(_ track: Track, to playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        guard !playlists[index].trackIDs.contains(track.id) else { return }
        playlists[index].trackIDs.append(track.id)
        save()
    }

    func remove(_ track: Track, from playlist: Playlist) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        playlists[index].trackIDs.removeAll { $0 == track.id }
        save()
    }

    // MARK: Search

    struct SearchResults {
        var tracks: [Track] = []
        var albums: [AlbumGroup] = []
        var artists: [ArtistGroup] = []
        var isEmpty: Bool { tracks.isEmpty && albums.isEmpty && artists.isEmpty }
    }

    func search(_ query: String) -> SearchResults {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return SearchResults() }
        let matchedTracks = sortedTracks.filter { track in
            track.title.lowercased().contains(needle)
                || track.artist.lowercased().contains(needle)
                || track.album.lowercased().contains(needle)
        }
        let matchedAlbums = albums.filter {
            $0.album.lowercased().contains(needle) || $0.albumArtist.lowercased().contains(needle)
        }
        let matchedArtists = artists.filter { $0.name.lowercased().contains(needle) }
        return SearchResults(tracks: matchedTracks, albums: matchedAlbums, artists: matchedArtists)
    }

    func rememberSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 1 else { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > 8 { recentSearches.removeLast() }
        save()
    }

    func clearRecentSearches() {
        recentSearches.removeAll()
        save()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: snapshotURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snapshot = try? decoder.decode(LibrarySnapshot.self, from: data) else { return }
        tracks = snapshot.tracks
        sources = snapshot.sources
        playlists = snapshot.playlists
        recentSearches = snapshot.recents
    }

    private func save() {
        let snapshot = LibrarySnapshot(
            tracks: tracks,
            sources: sources,
            playlists: playlists,
            recents: recentSearches
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        io.async { [snapshotURL] in
            try? data.write(to: snapshotURL, options: .atomic)
        }
    }
}

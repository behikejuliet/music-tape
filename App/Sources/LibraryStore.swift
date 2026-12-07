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
    private let defaults = UserDefaults.standard
    private let io = DispatchQueue(label: "dev.zakif.musictape.library", qos: .userInitiated)

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = support.appendingPathComponent("MusicTape", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        snapshotURL = root.appendingPathComponent("library.json")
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
        guard let base = resolve(bookmark: source.bookmark) else { return nil }
        return base.appendingPathComponent(track.relativePath)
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

    func importFolder(at url: URL, displayName: String? = nil) {
        guard let bookmark = try? url.bookmarkData() else {
            alert = LibraryAlert(title: "Tidak bisa mengakses folder", message: "iOS menolak bookmark untuk \(url.lastPathComponent).")
            return
        }
        let source = LibrarySource(
            id: UUID(),
            bookmark: bookmark,
            displayName: displayName ?? url.lastPathComponent,
            isFolder: true,
            addedAt: Date()
        )
        add(source: source, url: url)
    }

    func importFiles(at urls: [URL]) {
        for url in urls {
            guard let bookmark = try? url.bookmarkData() else { continue }
            let source = LibrarySource(
                id: UUID(),
                bookmark: bookmark,
                displayName: url.lastPathComponent,
                isFolder: false,
                addedAt: Date()
            )
            add(source: source, url: url)
        }
    }

    private func add(source: LibrarySource, url: URL) {
        isWorking = true
        statusLine = "Memindai \(source.displayName)…"

        let existing = Set(tracks.filter { $0.sourceID == source.id }.map(\.relativePath))

        io.async { [weak self] in
            guard let scoped = ScopedAccess(url) else {
                Task { @MainActor [weak self] in
                    self?.finish(imported: [], warnings: ["Akses folder ditolak."], source: nil)
                }
                return
            }
            let result = ImportEngine.scan(
                url: scoped.url,
                sourceID: source.id,
                isFolder: source.isFolder,
                existingRelativePaths: existing
            )
            let warnings = result.warnings
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sources.append(source)
                self.tracks.append(contentsOf: result.tracks)
                self.save()
                self.finish(imported: result.tracks, warnings: warnings, source: source)
            }
        }
    }

    private func finish(imported: [Track], warnings: [String], source: LibrarySource?) {
        isWorking = false
        statusLine = ""
        if imported.isEmpty {
            if let source {
                alert = LibraryAlert(
                    title: "Tidak ada audio baru",
                    message: "\(source.displayName) tidak berisi file audio baru (FLAC, WAV, AIFF, MP3, M4A, ALAC, OGG)."
                )
            } else if !warnings.isEmpty {
                alert = LibraryAlert(title: "Impor gagal", message: warnings.joined(separator: "\n"))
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

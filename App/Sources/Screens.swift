import SwiftUI

// MARK: - Track row

struct TrackRow: View {
    @EnvironmentObject private var player: PlaybackController
    @EnvironmentObject private var library: LibraryStore

    var track: Track
    var context: [Track]
    var showsArtwork: Bool = true
    var showsIndex: Bool = false
    var index: Int? = nil

    private var isCurrent: Bool { player.current?.id == track.id }

    var body: some View {
        Button {
            player.play(track, in: context)
            Haptics.impact(.light)
        } label: {
            HStack(spacing: 12) {
                if showsIndex, let index {
                    Text("\(index)")
                        .font(Typo.subheadline.monospacedDigit())
                        .foregroundStyle(isCurrent ? AM.red : AM.tertiary)
                        .frame(width: 22, alignment: .trailing)
                }
                if showsArtwork {
                    ArtworkView(key: track.artworkKey, palette: track.palette, corner: 5)
                        .frame(width: 48, height: 48)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(Typo.rowTitle)
                            .foregroundStyle(isCurrent ? AM.red : Color.white)
                            .lineLimit(1)
                        if track.favorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(AM.red)
                        }
                    }
                    HStack(spacing: 5) {
                        Text(track.artist)
                            .lineLimit(1)
                        QualityBadge(track: track)
                    }
                    .font(Typo.caption)
                    .foregroundStyle(AM.secondary)
                }
                Spacer(minLength: 6)
                if isCurrent {
                    NowPlayingBars(isPlaying: player.isPlaying)
                }
                Text(track.durationLabel)
                    .font(Typo.time)
                    .foregroundStyle(AM.tertiary)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                player.play(track, in: context)
            } label: {
                Label("Putar", systemImage: "play.fill")
            }
            Button { player.playNext(track) } label: {
                Label("Putar Berikutnya", systemImage: "text.insert")
            }
            Button { player.enqueue(track) } label: {
                Label("Tambahkan ke Antrean", systemImage: "text.badge.plus")
            }
            Button {
                library.toggleFavorite(track)
                Haptics.success()
            } label: {
                Label(track.favorite ? "Hapus dari Favorit" : "Sukai Lagu",
                      systemImage: track.favorite ? "heart.slash" : "heart")
            }
            if !library.playlists.isEmpty {
                Menu {
                    ForEach(library.playlists) { playlist in
                        Button(playlist.name) {
                            library.add(track, to: playlist)
                            Haptics.success()
                        }
                    }
                } label: {
                    Label("Tambah ke Daftar Putar", systemImage: "text.badge.plus")
                }
            }
            Divider()
            Button(role: .destructive) {
                library.delete(tracks: [track.id])
            } label: {
                Label("Hapus dari Perpustakaan", systemImage: "trash")
            }
        } preview: {
            HStack(spacing: 12) {
                ArtworkView(key: track.artworkKey, palette: track.palette, corner: 8)
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.title).font(Typo.headline).foregroundStyle(.white)
                    Text(track.subtitle).font(Typo.caption).foregroundStyle(AM.secondary)
                }
                Spacer()
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

// MARK: - Album card

struct AlbumCard: View {
    var album: AlbumGroup
    var index: Int
    var width: CGFloat? = nil

    @State private var appeared = false

    var body: some View {
        NavigationLink(value: album) {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkView(
                    key: album.artworkKey,
                    palette: album.first?.palette ?? PaletteBuilder.fallback,
                    corner: 8
                )
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
                Text(album.album)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(album.albumArtist)
                    .font(.system(size: 13))
                    .foregroundStyle(AM.secondary)
                    .lineLimit(1)
            }
            .frame(width: width)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.94)
            .animation(Motion.snappy.delay(Double(min(index, 8)) * Motion.staggerStep), value: appeared)
            .onAppear { appeared = true }
        }
        .buttonStyle(.cardPress)
        .scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .scaleEffect(phase.isIdentity ? 1 : 0.96)
                .opacity(phase.isIdentity ? 1 : 0.6)
        }
    }
}

// MARK: - Playlist mosaic

struct PlaylistArtwork: View {
    var tracks: [Track]
    var corner: CGFloat = 8

    var body: some View {
        let covers = Array(tracks.prefix(4))
        GeometryReader { proxy in
            let side = proxy.size.width
            ZStack {
                if covers.isEmpty {
                    ArtworkView(key: nil, palette: PaletteBuilder.fallback, corner: 0)
                } else if covers.count < 4 {
                    ArtworkView(key: covers[0].artworkKey, palette: covers[0].palette, corner: 0)
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            tile(covers[0], side: side / 2)
                            tile(covers[1], side: side / 2)
                        }
                        HStack(spacing: 0) {
                            tile(covers[2], side: side / 2)
                            tile(covers[3], side: side / 2)
                        }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    private func tile(_ track: Track, side: CGFloat) -> some View {
        ArtworkView(key: track.artworkKey, palette: track.palette, corner: 0)
            .frame(width: side, height: side)
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController
    @Binding var tab: AppTab

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if library.tracks.isEmpty {
                        EmptyLibraryView(
                            title: "Belum ada musik",
                            message: "Impor folder dari aplikasi Files. Music Tape memutar langsung dari lokasi aslinya — tanpa menyalin, tanpa akun."
                        )
                        importShortcut
                    } else {
                        heroCard
                        recentlyAdded
                        favorites
                        pickUp
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 150)
            }
            .scrollIndicators(.hidden)
            .background(AM.bg)
            .navigationTitle("Beranda")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        ImportButtons()
                        EQHeaderButton()
                    }
                }
            }
        }
    }

    private var heroCard: some View {
        let palette = library.recentlyAdded.first?.palette ?? PaletteBuilder.fallback
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: palette.prefix(3).map { Color(hex: $0) },
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(
                LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Koleksi Lokal")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.white)
                Text("\(library.tracks.count) lagu · \(library.albums.count) album · \(library.artists.count) artis")
                    .font(Typo.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
                Button {
                    if let first = library.recentlyAdded.first {
                        player.playQueue(library.recentlyAdded, startAt: 0)
                        _ = first
                    }
                } label: {
                    Label("Putar Semua", systemImage: "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                }
                .buttonStyle(.tactile)
                .padding(.top, 8)
            }
            .padding(18)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, AM.gutter)
    }

    private var recentlyAdded: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Baru Ditambahkan")
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(Array(library.albums.prefix(10).enumerated()), id: \.element.id) { index, album in
                        AlbumCard(album: album, index: index, width: 158)
                    }
                }
                .padding(.horizontal, AM.gutter)
            }
            .scrollIndicators(.hidden)
        }
    }

    private var favorites: some View {
        let tracks = library.sortedTracks.filter(\.favorite)
        return Group {
            if !tracks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SectionHeader(title: "Favorit")
                    ForEach(tracks.prefix(5)) { track in
                        TrackRow(track: track, context: tracks)
                            .padding(.horizontal, AM.gutter)
                    }
                }
            }
        }
    }

    private var pickUp: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "Lanjutkan")
            ForEach(Array(library.recentlyAdded.prefix(5))) { track in
                TrackRow(track: track, context: library.recentlyAdded)
                    .padding(.horizontal, AM.gutter)
            }
        }
    }

    private var importShortcut: some View {
        HStack(spacing: 12) {
            ImportButtons()
            Text("Ketuk + untuk mengimpor folder atau file audio")
                .font(Typo.caption)
                .foregroundStyle(AM.tertiary)
        }
        .padding(.horizontal, AM.gutter)
    }
}

/// Top-right control: the profile badge was pointless in an app with no account,
/// so it is now the EQ/DSP entry point — frosted circle, same tap physics.
struct EQHeaderButton: View {
    @EnvironmentObject private var player: PlaybackController
    @State private var showDSP = false

    var body: some View {
        Button {
            Haptics.impact(.light)
            showDSP = true
        } label: {
            Image(systemName: "slider.vertical.3")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.tactile)
        .accessibilityLabel("Equalizer dan DSP")
        .sheet(isPresented: $showDSP) {
            DSPSheet(eq: player.eqStore)
                .environmentObject(player)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
        }
    }
}

struct VersionFooter: View {
    var body: some View {
        Text("Music Tape v\(AppInfo.version)")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(AM.quaternary)
            .frame(maxWidth: .infinity)
            .padding(.top, 26)
            .accessibilityLabel("Versi aplikasi \(AppInfo.version)")
    }
}

// MARK: - Library

struct LibraryView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    LibraryLink(
                        symbol: "music.note.list",
                        title: "Daftar Putar",
                        detail: "\(library.playlists.count)",
                        value: LibraryRoute.playlists
                    )
                    LibraryLink(
                        symbol: "music.mic",
                        title: "Artis",
                        detail: "\(library.artists.count)",
                        value: LibraryRoute.artists
                    )
                    LibraryLink(
                        symbol: "square.stack",
                        title: "Album",
                        detail: "\(library.albums.count)",
                        value: LibraryRoute.albums
                    )
                    LibraryLink(
                        symbol: "music.note",
                        title: "Lagu",
                        detail: "\(library.tracks.count)",
                        value: LibraryRoute.songs
                    )

                    if !library.sources.isEmpty {
                        Text("SUMBER")
                            .font(.system(size: 12, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(AM.tertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, AM.gutter)
                            .padding(.top, 30)
                            .padding(.bottom, 8)

                        ForEach(library.sources) { source in
                            SourceRow(source: source)
                        }
                    }

                    if library.tracks.isEmpty {
                        EmptyLibraryView(
                            title: "Perpustakaan kosong",
                            message: "Belum ada file audio. Impor folder dari Files untuk mulai."
                        )
                    }

                    VersionFooter()
                }
                .padding(.top, 8)
                .padding(.bottom, 150)
            }
            .scrollIndicators(.hidden)
            .background(AM.bg)
            .navigationTitle("Perpustakaan")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        ImportButtons()
                        EQHeaderButton()
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if library.isWorking {
                    ImportProgressPill(text: library.statusLine.isEmpty ? "Memindai…" : library.statusLine)
                        .padding(.bottom, 150)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }
}

enum LibraryRoute: Hashable {
    case playlists, artists, albums, songs
}

struct LibraryLink: View {
    var symbol: String
    var title: String
    var detail: String
    var value: LibraryRoute

    var body: some View {
        NavigationLink(value: value) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(AM.red)
                    .frame(width: 26)
                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(.white)
                Spacer()
                Text(detail)
                    .font(Typo.subheadline)
                    .foregroundStyle(AM.tertiary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AM.quaternary)
            }
            .padding(.horizontal, AM.gutter)
            .frame(height: 46)
            .background(alignment: .bottom) {
                Rectangle()
                    .fill(AM.hairline)
                    .frame(height: 0.5)
                    .padding(.leading, 56)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SourceRow: View {
    @EnvironmentObject private var library: LibraryStore
    var source: LibrarySource

    var body: some View {
        let count = library.tracks.filter { $0.sourceID == source.id }.count
        HStack(spacing: 14) {
            Image(systemName: source.isFolder ? "folder" : "doc")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AM.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.displayName)
                    .font(Typo.rowTitle)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count) lagu")
                    .font(Typo.caption)
                    .foregroundStyle(AM.tertiary)
            }
            Spacer()
            Menu {
                Button(role: .destructive) {
                    library.removeSource(source)
                } label: {
                    Label("Hapus Sumber", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AM.tertiary)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, AM.gutter)
        .frame(height: 52)
    }
}

struct ImportProgressPill: View {
    var text: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(.white)
            Text(text).font(Typo.caption).foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassCapsule(opacity: 0.12)
    }
}

// MARK: - Songs

struct SongsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if library.tracks.isEmpty {
                        EmptyLibraryView(
                            title: "Belum ada lagu",
                            message: "Impor folder audio untuk mengisi daftar lagu."
                        )
                    } else {
                        ForEach(Array(library.sortedTracks.enumerated()), id: \.element.id) { index, track in
                            TrackRow(track: track, context: library.sortedTracks)
                                .padding(.horizontal, AM.gutter)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(AM.hairline)
                                        .frame(height: 0.5)
                                        .padding(.leading, AM.gutter + 60)
                                }
                        }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 150)
            }
            .scrollIndicators(.hidden)
            .background(AM.bg)
            .navigationTitle("Lagu")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        player.playQueue(library.sortedTracks.shuffled())
                    } label: {
                        Image(systemName: "shuffle")
                    }
                    .disabled(library.tracks.isEmpty)
                }
            }
        }
    }
}

// MARK: - Albums

struct AlbumsView: View {
    @EnvironmentObject private var library: LibraryStore

    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(Array(library.albums.enumerated()), id: \.element.id) { index, album in
                        AlbumCard(album: album, index: index)
                    }
                }
                .padding(.horizontal, AM.gutter)
                .padding(.top, 8)
                .padding(.bottom, 150)
            }
            .scrollIndicators(.hidden)
            .background(AM.bg)
            .navigationTitle("Album")
            .overlay {
                if library.albums.isEmpty {
                    EmptyLibraryView(title: "Belum ada album", message: "Album muncul otomatis dari tag lagu yang diimpor.")
                }
            }
        }
    }
}

struct AlbumDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController
    var album: AlbumGroup

    private var live: AlbumGroup {
        library.albums.first(where: { $0.id == album.id }) ?? album
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StretchyImageHeader(
                    artworkKey: live.artworkKey,
                    palette: live.first?.palette ?? PaletteBuilder.fallback,
                    height: 280
                )
                .overlay(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(live.album)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(live.albumArtist)
                            .font(Typo.subheadline)
                            .foregroundStyle(AM.secondary)
                        Text("\(live.count) lagu · \(Track.timeLabel(live.duration))")
                            .font(Typo.caption)
                            .foregroundStyle(AM.tertiary)
                    }
                    .padding(.horizontal, AM.gutter)
                    .padding(.bottom, 14)
                }

                HStack(spacing: 12) {
                    Button {
                        player.playQueue(live.tracks)
                    } label: {
                        Label("Putar", systemImage: "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 11)
                            .background(AM.red, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.tactile)

                    Button {
                        player.playQueue(live.tracks.shuffled())
                    } label: {
                        Label("Acak", systemImage: "shuffle")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 11)
                            .background(Color.white.opacity(0.10), in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.tactile)
                    Spacer()
                }
                .padding(.horizontal, AM.gutter)
                .padding(.vertical, 16)

                ForEach(Array(live.tracks.enumerated()), id: \.element.id) { index, track in
                    TrackRow(
                        track: track,
                        context: live.tracks,
                        showsArtwork: false,
                        showsIndex: true,
                        index: index + 1
                    )
                    .padding(.horizontal, AM.gutter)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(AM.hairline).frame(height: 0.5).padding(.horizontal, AM.gutter)
                    }
                }

                Text("Metadata")
                    .font(Typo.caption)
                    .foregroundStyle(AM.tertiary)
                    .padding(.horizontal, AM.gutter)
                    .padding(.top, 22)
                if let first = live.first {
                    Text("\(first.container.uppercased()) · \(first.resolutionLabel) · \(first.channelCount == 1 ? "Mono" : "Stereo")")
                        .font(Typo.caption)
                        .foregroundStyle(AM.secondary)
                        .padding(.horizontal, AM.gutter)
                        .padding(.top, 4)
                }
                Spacer(minLength: 140)
            }
        }
        .scrollIndicators(.hidden)
        .background(AM.bg)
        .navigationBarTitleDisplayMode(.inline)
        .coordinateSpace(name: "scroll")
    }
}

extension View {
    func libraryDestinations() -> some View {
        Group {
            self
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .playlists: PlaylistsView()
                    case .artists: ArtistsView()
                    case .albums: AlbumsView()
                    case .songs: SongsView()
                    }
                }
                .navigationDestination(for: AlbumGroup.self) { AlbumDetailView(album: $0) }
                .navigationDestination(for: ArtistGroup.self) { ArtistDetailView(artist: $0) }
                .navigationDestination(for: Playlist.self) { PlaylistDetailView(playlist: $0) }
        }
    }
}

// MARK: - Artists

struct ArtistsView: View {
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(library.artists) { artist in
                        NavigationLink(value: artist) {
                            HStack(spacing: 14) {
                                ArtworkView(
                                    key: artist.artworkKey,
                                    palette: artist.tracks.first?.palette ?? PaletteBuilder.fallback,
                                    corner: 22
                                )
                                .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name)
                                        .font(Typo.rowTitle)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text("\(artist.albumCount) album · \(artist.tracks.count) lagu")
                                        .font(Typo.caption)
                                        .foregroundStyle(AM.tertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AM.quaternary)
                            }
                            .padding(.horizontal, AM.gutter)
                            .frame(height: 62)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 150)
            }
            .scrollIndicators(.hidden)
            .background(AM.bg)
            .navigationTitle("Artis")
            .overlay {
                if library.artists.isEmpty {
                    EmptyLibraryView(title: "Belum ada artis", message: "Nama artis diambil dari tag setiap lagu.")
                }
            }
        }
    }
}

struct ArtistDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController
    var artist: ArtistGroup

    private let columns = [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(artist.name)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(artist.albumCount) album · \(artist.tracks.count) lagu")
                        .font(Typo.caption)
                        .foregroundStyle(AM.tertiary)
                }
                .padding(.horizontal, AM.gutter)

                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(Array(library.albums(of: artist).enumerated()), id: \.element.id) { index, album in
                        AlbumCard(album: album, index: index)
                    }
                }
                .padding(.horizontal, AM.gutter)

                SectionHeader(title: "Lagu")
                ForEach(artist.tracks.sorted(by: { $0.title < $1.title })) { track in
                    TrackRow(track: track, context: artist.tracks)
                        .padding(.horizontal, AM.gutter)
                }
                Spacer(minLength: 140)
            }
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
        .background(AM.bg)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Playlists

struct PlaylistsView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showCreate = false
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(library.playlists) { playlist in
                        NavigationLink(value: playlist) {
                            HStack(spacing: 14) {
                                PlaylistArtwork(tracks: library.tracks(of: playlist), corner: 6)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name)
                                        .font(Typo.rowTitle)
                                        .foregroundStyle(.white)
                                    Text("\(playlist.trackIDs.count) lagu")
                                        .font(Typo.caption)
                                        .foregroundStyle(AM.tertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(AM.quaternary)
                            }
                            .padding(.horizontal, AM.gutter)
                            .frame(height: 66)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 150)
            }
            .scrollIndicators(.hidden)
            .background(AM.bg)
            .navigationTitle("Daftar Putar")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tick()
                        showCreate = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .overlay {
                if library.playlists.isEmpty {
                    EmptyLibraryView(
                        title: "Belum ada daftar putar",
                        message: "Buat daftar putar pertama, lalu tambahkan lagu lewat tekan lama.",
                        actionTitle: "Buat Daftar Putar"
                    ) { showCreate = true }
                }
            }
            .alert("Daftar Putar Baru", isPresented: $showCreate) {
                TextField("Nama", text: $newName)
                Button("Batal", role: .cancel) { newName = "" }
                Button("Buat") {
                    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    library.createPlaylist(named: trimmed)
                    newName = ""
                    Haptics.success()
                }
            }
        }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController
    @Environment(\.dismiss) private var dismiss
    var playlist: Playlist
    @State private var showRename = false
    @State private var draftName = ""

    private var live: Playlist {
        library.playlists.first(where: { $0.id == playlist.id }) ?? playlist
    }

    private var tracks: [Track] { library.tracks(of: live) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom, spacing: 16) {
                    PlaylistArtwork(tracks: tracks, corner: 10)
                        .frame(width: 132, height: 132)
                        .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(live.name)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text("\(tracks.count) lagu")
                            .font(Typo.caption)
                            .foregroundStyle(AM.tertiary)
                    }
                    Spacer()
                }
                .padding(.horizontal, AM.gutter)
                .padding(.top, 8)

                HStack(spacing: 12) {
                    Button {
                        player.playQueue(tracks)
                    } label: {
                        Label("Putar", systemImage: "play.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 11)
                            .background(AM.red, in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.tactile)
                    .disabled(tracks.isEmpty)
                    Spacer()
                    Menu {
                        Button {
                            draftName = live.name
                            showRename = true
                        } label: {
                            Label("Ganti Nama", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            library.delete(live)
                            dismiss()
                        } label: {
                            Label("Hapus Daftar Putar", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AM.secondary)
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, AM.gutter)

                if tracks.isEmpty {
                    EmptyLibraryView(
                        title: "Daftar putar kosong",
                        message: "Tekan lama sebuah lagu, lalu pilih Tambah ke Daftar Putar."
                    )
                } else {
                    ForEach(tracks) { track in
                        TrackRow(track: track, context: tracks)
                            .padding(.horizontal, AM.gutter)
                            .contextMenu {
                                Button(role: .destructive) {
                                    library.remove(track, from: live)
                                } label: {
                                    Label("Keluarkan dari Daftar", systemImage: "minus.circle")
                                }
                            }
                    }
                }
                Spacer(minLength: 140)
            }
        }
        .scrollIndicators(.hidden)
        .background(AM.bg)
        .navigationBarTitleDisplayMode(.inline)
        .alert("Ganti Nama", isPresented: $showRename) {
            TextField("Nama", text: $draftName)
            Button("Batal", role: .cancel) {}
            Button("Simpan") {
                let trimmed = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { library.rename(live, to: trimmed) }
            }
        }
    }
}

extension Notification.Name {
    static let musicTapeImportTapped = Notification.Name("musictape.import.tapped")
}

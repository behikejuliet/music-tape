import SwiftUI

// MARK: - Local search

struct LocalSearchView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController

    enum Scope: String, CaseIterable, Identifiable {
        case all = "Semua"
        case songs = "Lagu"
        var id: String { rawValue }
    }

    @State private var query = ""
    @State private var scope: Scope = .all
    @FocusState private var focused: Bool
    @StateObject private var keyboard = KeyboardObserver()

    private var results: LibraryStore.SearchResults { library.search(query) }

    var body: some View {
        VStack(spacing: 0) {
            scopePicker
                .padding(.horizontal, AM.gutter)
                .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        recentSection
                    } else {
                        resultSections
                    }
                    Spacer(minLength: 160)
                }
                .padding(.top, 18)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(AM.bg)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            searchField
                .padding(.horizontal, AM.gutter)
                .padding(.bottom, keyboard.height > 0 ? keyboard.height + 8 : 74)
                .padding(.top, 6)
                .background(
                    LinearGradient(
                        colors: [.black.opacity(0), .black.opacity(0.85)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                )
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if query.isEmpty { focused = false }
        }
    }

    private var scopePicker: some View {
        HStack(spacing: 0) {
            ForEach(Scope.allCases) { item in
                let selected = scope == item
                Button {
                    Haptics.tick()
                    withAnimation(Motion.snappy) { scope = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.86))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                                    .matchedGeometryEffect(id: "searchScope", in: scopeNamespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.cardPress)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.06), in: Capsule(style: .continuous))
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
    }

    @Namespace private var scopeNamespace

    private var recentSection: some View {
        Group {
            if !library.recentSearches.isEmpty {
                HStack {
                    Text("Baru Dicari")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Bersihkan") {
                        withAnimation(Motion.smooth) { library.clearRecentSearches() }
                    }
                    .font(Typo.subheadline)
                    .foregroundStyle(AM.red)
                }
                .padding(.horizontal, AM.gutter)
                .padding(.bottom, 8)

                ForEach(library.recentSearches, id: \.self) { term in
                    Button {
                        query = term
                        library.rememberSearch(term)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 15))
                                .foregroundStyle(AM.tertiary)
                            Text(term)
                                .font(Typo.rowTitle)
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AM.quaternary)
                        }
                        .padding(.horizontal, AM.gutter)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(AM.tertiary)
                    Text("Cari di perpustakaan lokal")
                        .font(Typo.headline)
                        .foregroundStyle(.white)
                    Text("Judul, artis, atau album. Tidak ada yang dikirim ke internet.")
                        .font(Typo.caption)
                        .foregroundStyle(AM.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            }
        }
    }

    @ViewBuilder
    private var resultSections: some View {
        if results.isEmpty {
            VStack(spacing: 8) {
                Text("Tidak ada hasil untuk “\(query)”")
                    .font(Typo.headline)
                    .foregroundStyle(.white)
                Text("Coba kata kunci lain.")
                    .font(Typo.caption)
                    .foregroundStyle(AM.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else {
            if scope == .all, !results.artists.isEmpty {
                SectionHeader(title: "Artis")
                ForEach(results.artists.prefix(3)) { artist in
                    NavigationLink(value: artist) {
                        HStack(spacing: 12) {
                            ArtworkView(
                                key: artist.artworkKey,
                                palette: artist.tracks.first?.palette ?? PaletteBuilder.fallback,
                                corner: 20
                            )
                            .frame(width: 40, height: 40)
                            Text(artist.name).font(Typo.rowTitle).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AM.quaternary)
                        }
                        .padding(.horizontal, AM.gutter)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if scope == .all, !results.albums.isEmpty {
                SectionHeader(title: "Album")
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(Array(results.albums.prefix(10).enumerated()), id: \.element.id) { index, album in
                            AlbumCard(album: album, index: index, width: 140)
                        }
                    }
                    .padding(.horizontal, AM.gutter)
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }

            SectionHeader(title: "Lagu")
            ForEach(results.tracks) { track in
                TrackRow(track: track, context: results.tracks)
                    .padding(.horizontal, AM.gutter)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AM.tertiary)
                TextField("Artis, Lagu, Album, dll", text: $query)
                    .font(Typo.body)
                    .foregroundStyle(.white)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { library.rememberSearch(query) }
                if !query.isEmpty {
                    Button {
                        withAnimation(Motion.snappy) { query = "" }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(AM.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                Image(systemName: "mic.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(AM.tertiary)
                    .opacity(query.isEmpty ? 1 : 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color.white.opacity(0.10), in: Capsule(style: .continuous))

            if focused || !query.isEmpty {
                Button {
                    Haptics.tick()
                    focused = false
                    withAnimation(Motion.snappy) { query = "" }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.tactile)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Motion.snappy, value: focused)
        .animation(Motion.snappy, value: query.isEmpty)
    }
}

import SwiftUI
import UIKit

// MARK: - App entry

@main
struct MusicTapeApp: App {
    @StateObject private var library: LibraryStore
    @StateObject private var player: PlaybackController

    init() {
        let store = LibraryStore()
        _library = StateObject(wrappedValue: store)
        _player = StateObject(wrappedValue: PlaybackController(library: store))
        Self.configureAppearance()
        Haptics.prepare()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .preferredColorScheme(.dark)
                .tint(AM.red)
        }
    }

    /// Transparent at rest, system chrome blur the moment content scrolls under
    /// the bar — the native progressive nav-bar material.
    private static func configureAppearance() {
        let scrollEdge = UINavigationBarAppearance()
        scrollEdge.configureWithTransparentBackground()
        scrollEdge.backgroundColor = .clear
        scrollEdge.shadowColor = .clear
        scrollEdge.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        scrollEdge.titleTextAttributes = [.foregroundColor: UIColor.white]

        let standard = UINavigationBarAppearance()
        standard.configureWithDefaultBackground()
        standard.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
        standard.backgroundColor = UIColor(white: 0.04, alpha: 0.72)
        standard.shadowColor = .clear
        standard.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        standard.titleTextAttributes = [.foregroundColor: UIColor.white]

        UINavigationBar.appearance().scrollEdgeAppearance = scrollEdge
        UINavigationBar.appearance().standardAppearance = standard
        UINavigationBar.appearance().compactAppearance = standard
        UINavigationBar.appearance().tintColor = UIColor(AM.red)
    }
}

// MARK: - Root

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlaybackController
    @State private var tab: AppTab = .home

    var body: some View {
        ZStack(alignment: .bottom) {
            AM.bg.ignoresSafeArea()

            NavigationStack {
                content
                    .libraryDestinations()
            }
            .alert(item: $library.alert) { item in
                Alert(
                    title: Text(item.title),
                    message: Text(item.message),
                    dismissButton: .default(Text("Oke"))
                )
            }

            VStack(spacing: 8) {
                Color.clear.frame(height: AM.miniHeight)
                FloatingTabBar(tab: $tab) {
                    withAnimation(Motion.snappy) { tab = .search }
                }
            }
            .padding(.bottom, 8)
            .opacity(player.isExpanded ? 0 : 1)
            .animation(Motion.smooth, value: player.isExpanded)
            .allowsHitTesting(!player.isExpanded)
            .zIndex(5)

            PlayerSurface(
                screen: ScreenMetrics.size,
                safeTop: ScreenMetrics.safeTop,
                safeBottom: ScreenMetrics.safeBottom
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .ignoresSafeArea()
            .zIndex(10)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .alert(
            "Tidak bisa memutar",
            isPresented: Binding(
                get: { player.errorMessage != nil },
                set: { if !$0 { player.errorMessage = nil } }
            ),
            actions: { Button("Oke", role: .cancel) { player.errorMessage = nil } },
            message: { Text(player.errorMessage ?? "") }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .home:
            HomeView(tab: $tab).transition(.opacity)
        case .songs:
            SongsView().transition(.opacity)
        case .library:
            LibraryView().transition(.opacity)
        case .search:
            LocalSearchView().transition(.opacity)
        }
    }
}

// MARK: - Screen metrics

/// The player morph is anchored to absolute screen coordinates, so it needs the
/// real device frame and insets rather than a safe-area-relative proposal.
enum ScreenMetrics {
    static var size: CGSize {
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
           let window = scene.windows.first(where: \.isKeyWindow) {
            return window.bounds.size
        }
        return UIScreen.main.bounds.size
    }

    static var safeTop: CGFloat { window?.safeAreaInsets.top ?? 47 }
    static var safeBottom: CGFloat { window?.safeAreaInsets.bottom ?? 34 }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }
}
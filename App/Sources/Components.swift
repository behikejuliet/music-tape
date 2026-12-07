import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Artwork

struct ArtworkView: View {
    var key: String? = nil
    var palette: [UInt32]
    var corner: CGFloat = AM.artworkRadius

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image = ArtworkStore.shared.image(for: key) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        )
    }

    private var placeholder: some View {
        let colors = palette.isEmpty ? PaletteBuilder.fallback : palette
        return ZStack {
            LinearGradient(
                colors: colors.prefix(3).map { Color(hex: $0) },
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .blendMode(.overlay)
        }
    }
}

// MARK: - Quality badge

struct QualityBadge: View {
    var track: Track

    var body: some View {
        if track.quality != .lossy {
            Text(track.quality == .hiRes ? "HI-RES" : "LOSSLESS")
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.4)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .overlay(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
                )
                .accessibilityLabel(track.quality.label ?? "Lossless")
        }
    }
}

// MARK: - Spectrum

/// Thin 44-band spectrum. Reads the analyser on the display clock instead of
/// publishing, so 120 Hz costs one Canvas redraw and zero object churn.
struct SpectrumView: View {
    var analyzer: AudioAnalyzer
    var isActive: Bool
    var tint: Color = .white
    var barHeight: CGFloat = 22

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isActive)) { _ in
            let values = analyzer.snapshot()
            Canvas { context, size in
                let count = values.count
                guard count > 0 else { return }
                let gap = size.width / CGFloat(count) * 0.42
                let width = max(1, size.width / CGFloat(count) - gap)
                for (index, value) in values.enumerated() {
                    let height = max(1.5, CGFloat(value) * size.height)
                    let x = CGFloat(index) * (width + gap)
                    let rect = CGRect(x: x, y: size.height - height, width: width, height: height)
                    let alpha = 0.25 + 0.75 * Double(value)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: width / 2, style: .continuous),
                        with: .color(tint.opacity(alpha))
                    )
                }
            }
            .drawingGroup()
        }
        .frame(height: barHeight)
        .allowsHitTesting(false)
    }
}

// MARK: - Scrubber

struct Scrubber: View {
    @ObservedObject var player: PlaybackController
    /// Paused while the surface is collapsed: a 120 Hz clock behind an invisible
    /// view is pure battery cost with nothing on screen to show for it.
    var isActive: Bool = true

    @State private var isDragging = false
    @State private var dragFraction: Double = 0
    @State private var isTouching = false

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                TimelineView(.animation(minimumInterval: 1.0 / 120.0, paused: !isActive)) { _ in
                    let fraction = isDragging ? dragFraction : liveFraction
                    let height: CGFloat = isTouching ? 9 : 4
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(0.20))
                            .frame(height: height)
                        Capsule(style: .continuous)
                            .fill(Color.white)
                            .frame(width: max(0, width * fraction), height: height)
                            .shadow(color: .white.opacity(isTouching ? 0.30 : 0), radius: 6)
                        Circle()
                            .fill(Color.white)
                            .frame(width: isTouching ? 15 : 10, height: isTouching ? 15 : 10)
                            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                            .offset(x: max(0, width * fraction) - (isTouching ? 7.5 : 5))
                            .opacity(isDragging ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                isTouching = true
                                Haptics.impact(.soft, intensity: 0.6)
                            }
                            dragFraction = min(1, max(0, value.location.x / width))
                        }
                        .onEnded { value in
                            let target = min(1, max(0, value.location.x / width))
                            dragFraction = target
                            isDragging = false
                            isTouching = false
                            player.seek(toProgress: target)
                            Haptics.impact(.light, intensity: 0.5)
                        }
                )
            }
            .frame(height: 22)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { _ in
                let elapsed = isDragging ? player.duration * dragFraction : player.elapsed
                HStack {
                    Text(Track.timeLabel(elapsed))
                    Spacer()
                    Text("-" + Track.timeLabel(max(0, player.duration - elapsed)))
                }
                .font(Typo.time)
                .foregroundStyle(isTouching ? Color.white : AM.tertiary)
                .scaleEffect(isTouching ? 1.06 : 1, anchor: .center)
                .animation(Motion.snappy, value: isTouching)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var liveFraction: Double {
        guard player.duration > 0 else { return 0 }
        return min(1, max(0, player.elapsed / player.duration))
    }
}

// MARK: - Tabs

enum AppTab: Hashable {
    case home, songs, library, search
}

struct FloatingTabBar: View {
    @Binding var tab: AppTab
    var onSearch: () -> Void

    private struct Item: Identifiable {
        var id: AppTab
        var title: String
        var symbol: String
    }

    private let items: [Item] = [
        Item(id: .home, title: "Beranda", symbol: "house.fill"),
        Item(id: .songs, title: "Lagu", symbol: "music.note.list"),
        Item(id: .library, title: "Perpustakaan", symbol: "square.stack.fill")
    ]

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach(items) { item in
                    let selected = tab == item.id
                    Button {
                        guard tab != item.id else { return }
                        Haptics.tick()
                        withAnimation(Motion.snappy) { tab = item.id }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 19, weight: .regular))
                                .symbolRenderingMode(.hierarchical)
                            Text(item.title)
                                .font(Typo.tabLabel)
                        }
                        .foregroundStyle(selected ? AM.red : Color.white.opacity(0.92))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.10))
                                    .matchedGeometryEffect(id: "tabPill", in: tabNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.cardPress)
                }
            }
            .padding(4)
            .frame(height: AM.tabHeight)
            .glassCapsule(opacity: 0.10)

            Button {
                Haptics.tick()
                onSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 60)
            }
            .buttonStyle(.tactile)
            .glassCapsule(opacity: 0.10)
        }
        .padding(.horizontal, AM.gutter)
    }

    @Namespace private var tabNamespace
}

// MARK: - Scroll offset

struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct ScrollOffsetReader: View {
    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(
                key: ScrollOffsetKey.self,
                value: proxy.frame(in: .named("scroll")).minY
            )
        }
        .frame(height: 0)
    }
}

// MARK: - Stretchy header

struct StretchyImageHeader: View {
    var artworkKey: String?
    var palette: [UInt32]
    var height: CGFloat
    var corner: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let minY = proxy.frame(in: .named("scroll")).minY
            ArtworkView(key: artworkKey, palette: palette, corner: 0)
                .frame(width: proxy.size.width, height: height)
                .scaleEffect(minY > 0 ? 1 + minY / height : 1, anchor: .bottom)
                .offset(y: minY > 0 ? -minY : 0)
                .overlay(
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35), .black],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: height * 0.5)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                )
                .clipped()
        }
        .frame(height: height)
    }
}

// MARK: - Small pieces

struct SectionHeader: View {
    var title: String
    var action: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(Typo.section)
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            if let action, let onAction {
                Button(action: onAction) {
                    Text(action)
                        .font(Typo.subheadline)
                        .foregroundStyle(AM.red)
                }
                .buttonStyle(.cardPress)
            }
        }
        .padding(.horizontal, AM.gutter)
    }
}

struct EmptyLibraryView: View {
    var title: String
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.white.opacity(0.05)).frame(width: 92, height: 92)
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(AM.red)
            }
            Text(title)
                .font(Typo.title)
                .foregroundStyle(.white)
            Text(message)
                .font(Typo.subheadline)
                .foregroundStyle(AM.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(Typo.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(AM.red, in: Capsule(style: .continuous))
                }
                .buttonStyle(.tactile)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

struct NowPlayingBars: View {
    var isPlaying: Bool

    var body: some View {
        Image(systemName: "waveform")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(AM.red)
            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
            .accessibilityLabel(isPlaying ? "Sedang diputar" : "Dijeda")
    }
}

// MARK: - Keyboard

/// The player and tab bar are pinned absolutely, so the layout deliberately
/// ignores the keyboard; screens that own a field compensate with this.
final class KeyboardObserver: ObservableObject {
    @Published private(set) var height: CGFloat = 0

    private var changeObserver: NSObjectProtocol?
    private var hideObserver: NSObjectProtocol?

    init() {
        changeObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let screenHeight = UIScreen.main.bounds.height
            let visible = max(0, screenHeight - frame.origin.y)
            self?.height = visible
        }
        hideObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.height = 0
        }
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        if let hideObserver { NotificationCenter.default.removeObserver(hideObserver) }
    }
}
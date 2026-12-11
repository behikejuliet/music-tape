import SwiftUI
import QuartzCore

// MARK: - SpringAnimator

/// A display-linked spring that owns its own presentation value.
///
/// SwiftUI's implicit animations always start a new animation from the value
/// you assign, not from what is on screen, so a second finger on a moving
/// surface would jump. This animator keeps `value` and `velocity` in lockstep
/// with the pixels, which makes every grab a true interruption: the drag reads
/// the live value and the release hands the finger's velocity back to the
/// spring. Frame rate follows ProMotion (up to 120 Hz).
/// NSObject is required, not cosmetic: `CADisplayLink(target:selector:)` calls
/// into an Objective-C selector, and only NSObject subclasses may expose `@objc`
/// members (and are retained by the run loop correctly).
final class SpringAnimator: NSObject, ObservableObject {
    @Published private(set) var value: CGFloat

    var response: CGFloat = 0.48
    var damping: CGFloat = 0.82

    private(set) var velocity: CGFloat = 0
    private var target: CGFloat
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    init(value: CGFloat = 0) {
        self.value = value
        self.target = value
        super.init()
    }

    deinit {
        displayLink?.invalidate()
    }

    var isRunning: Bool { displayLink != nil }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = 0
    }

    /// Called on touch-down: freeze the spring where it stands, keep velocity
    /// because the caller is about to hand it back.
    func grab() {
        velocity = 0
        stop()
    }

    /// 1:1 tracking — no spring, the finger owns the value.
    func track(_ newValue: CGFloat) {
        stop()
        value = newValue
    }

    func animate(to newTarget: CGFloat, velocity initialVelocity: CGFloat = 0) {
        target = newTarget
        velocity = initialVelocity
        guard displayLink == nil else { return }
        lastTimestamp = 0
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastTimestamp == 0 { lastTimestamp = now }
        let elapsed = CGFloat(max(0, min(1.0 / 20.0, now - lastTimestamp)))
        lastTimestamp = now
        guard elapsed > 0 else { return }

        let omega = 2 * .pi / max(0.08, response)
        let zeta = max(0.2, damping)
        let substeps = max(1, Int(ceil(elapsed / (1.0 / 240.0))))
        let h = elapsed / CGFloat(substeps)

        for _ in 0..<substeps {
            let acceleration = -2 * zeta * omega * velocity - omega * omega * (value - target)
            velocity += acceleration * h
            value += velocity * h
        }

        if abs(value - target) < 0.0008 && abs(velocity) < 0.01 {
            value = target
            velocity = 0
            stop()
        }
    }
}

// MARK: - Fluid background

struct FluidBackground: View {
    var palette: [UInt32]
    var isPlaying: Bool
    var analyzer: AudioAnalyzer

    @State private var previous: [UInt32] = PaletteBuilder.fallback
    @State private var current: [UInt32] = PaletteBuilder.fallback
    @State private var dissolve: Double = 1

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            TimelineView(.animation(minimumInterval: 1.0 / 120.0)) { timeline in
                let time = Float(
                    timeline.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1_000)
                )
                let energy = Float(isPlaying ? min(1, analyzer.bassEnergy * 1.25) : 0)
                ZStack {
                    // Base wash: also the safety net if Metal is unavailable.
                    LinearGradient(
                        colors: current.prefix(3).map { Color(hex: $0) },
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .opacity(0.5)

                    mesh(palette: previous, size: size, time: time, energy: energy)
                    mesh(palette: current, size: size, time: time, energy: energy)
                        .opacity(dissolve)
                }
            }
        }
        .onAppear {
            current = palette.isEmpty ? PaletteBuilder.fallback : palette
            previous = current
        }
        .onChange(of: palette) { _, newValue in
            guard newValue != current else { return }
            previous = current
            current = newValue.isEmpty ? PaletteBuilder.fallback : newValue
            dissolve = 0
            withAnimation(.easeInOut(duration: Motion.paletteFade)) { dissolve = 1 }
        }
        .allowsHitTesting(false)
    }

    private func mesh(palette: [UInt32], size: CGSize, time: Float, energy: Float) -> some View {
        let colors = palette.count >= 4 ? palette : PaletteBuilder.fallback
        return Rectangle()
            .fill(Color.black)
            .colorEffect(
                ShaderLibrary.musicTapeFluid(
                    .float2(Float(size.width), Float(size.height)),
                    .float(time),
                    .color(Color(hex: colors[0])),
                    .color(Color(hex: colors[1])),
                    .color(Color(hex: colors[2])),
                    .color(Color(hex: colors[3])),
                    .float(energy),
                    .float(0.94)
                )
            )
    }
}

// MARK: - PlayerSurface

struct PlayerSurface: View {
    @EnvironmentObject private var player: PlaybackController
    @EnvironmentObject private var library: LibraryStore

    var screen: CGSize
    var safeTop: CGFloat
    var safeBottom: CGFloat

    @StateObject private var animator = SpringAnimator(value: 0)
    @State private var isDragging = false
    @State private var grabMorph: CGFloat = 0
    @State private var grabTranslation: CGFloat = 0
    @State private var lastDragTranslation: CGFloat = 0
    @State private var lastDragTime: CFTimeInterval = 0
    @State private var dragVelocity: CGFloat = 0
    @State private var showDSP = false
    @State private var showQueue = false
    @State private var showInfo = false
    @State private var showLyrics = false

    private var morph: CGFloat { animator.value }

    private var miniRect: CGRect {
        CGRect(
            x: AM.gutter,
            y: screen.height - safeBottom - 78 - AM.miniHeight,
            width: screen.width - AM.gutter * 2,
            height: AM.miniHeight
        )
    }

    private var fullRect: CGRect {
        CGRect(origin: .zero, size: screen)
    }

    private var container: CGRect { lerp(miniRect, fullRect, morph) }

    private var artSide: CGFloat {
        min(screen.width - 76, screen.height * 0.395)
    }

    private var artRectMini: CGRect {
        CGRect(x: miniRect.minX + 9, y: miniRect.minY + 9, width: AM.miniArt, height: AM.miniArt)
    }

    private var artRectFull: CGRect {
        CGRect(
            x: (screen.width - artSide) / 2,
            y: safeTop + (screen.height > 750 ? 54 : 36),
            width: artSide,
            height: artSide
        )
    }

    private var artRect: CGRect { lerp(artRectMini, artRectFull, morph) }

    private var contentTop: CGFloat {
        (artRect.maxY - container.minY) + (screen.height > 750 ? 26 : 18)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            dragCatchArea
            artwork
            miniRow
                .opacity(Double(max(0, 1 - morph * 2.4)))
                .allowsHitTesting(morph < 0.35)
            fullContent
                .opacity(Double(max(0, min(1, (morph - 0.32) / 0.5))))
                .allowsHitTesting(morph > 0.7)
        }
        .frame(width: container.width, height: container.height, alignment: .topLeading)
        .offset(x: container.minX, y: container.minY)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .zIndex(10)
    }

    private var cornerRadius: CGFloat {
        let base = AM.miniHeight / 2
        return max(0, base * (1 - morph))
    }

    // MARK: Background

    private var background: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                )
                .opacity(Double(max(0, 1 - morph * 2)))

            if morph > 0.02, let track = player.current {
                FluidBackground(
                    palette: track.palette,
                    isPlaying: player.isPlaying,
                    analyzer: player.analyzer
                )
                .overlay(
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.08), location: 0),
                            .init(color: .black.opacity(0.18), location: 0.45),
                            .init(color: .black.opacity(0.62), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .opacity(Double(min(1, morph * 1.6)))
            }
        }
        .frame(width: container.width, height: container.height)
        .clipped()
    }

    // MARK: Artwork

    private var artwork: some View {
        let side = artRect.width
        let isPausedScale: CGFloat = player.isPlaying ? 1.0 : 0.86
        let scale = 1 - (1 - isPausedScale) * morph
        let track = player.current

        return ArtworkView(
            key: track?.artworkKey,
            palette: track?.palette ?? PaletteBuilder.fallback,
            corner: lerp(AM.artworkRadius, 14, morph)
        )
        .frame(width: side, height: side)
        .scaleEffect(scale)
        .shadow(
            color: Color(hex: track?.palette.first ?? 0x2B1A2E).opacity(0.45 * Double(morph)),
            radius: 28 * morph + 8,
            x: 0,
            y: 18 * morph + 3
        )
        .shadow(color: .black.opacity(0.35), radius: 12 * morph + 3, y: 6 * morph + 1)
        .position(
            x: artRect.midX - container.minX,
            y: artRect.midY - container.minY
        )
        .animation(Motion.morph, value: player.isPlaying)
        .simultaneousGesture(morphGesture)
        .onTapGesture {
            if morph < 0.5 { expand() }
        }
    }

    // MARK: Mini row

    @ViewBuilder
    private var miniRow: some View {
        HStack(spacing: 10) {
            Spacer().frame(width: AM.miniArt + 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "Tidak Diputar")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(player.current?.artist ?? "Pilih lagu untuk mulai")
                    .font(.system(size: 12))
                    .foregroundStyle(AM.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                player.togglePlayPause()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.tactile)

            PlayerIconButton(symbol: "forward.fill", size: 17, weight: .semibold) {
                player.next()
            }
            .frame(width: 34, height: 34)
        }
        .padding(.trailing, 12)
        .frame(width: container.width, height: container.height)
        .contentShape(Rectangle())
        .gesture(morphGesture)
        .onTapGesture { expand() }
        .offset(x: 0, y: 0)
    }

    // MARK: Full content

    private var fullContent: some View {
        VStack(spacing: 14) {
            titleBlock
            Scrubber(player: player, isActive: player.isExpanded)
            transport
            volumeRow
            SpectrumView(
                analyzer: player.analyzer,
                isActive: player.isPlaying && player.isExpanded,
                tint: .white,
                barHeight: 18
            )
            .padding(.horizontal, 4)
            .opacity(0.75)
            bottomRow
        }
        .padding(.horizontal, 24)
        .padding(.bottom, safeBottom + 12)
        .frame(width: container.width, height: container.height, alignment: .bottom)
        .overlay(alignment: .top) {
            grabber
        }
    }

    private var grabber: some View {
        Capsule()
            .fill(Color.white.opacity(0.32))
            .frame(width: 38, height: 5)
            .padding(.top, 10)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(morphGesture)
    }

    private var titleBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(player.current?.title ?? "Tidak Diputar")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(player.current?.artist ?? "Music Tape")
                        .font(.system(size: 16))
                        .foregroundStyle(AM.secondary)
                        .lineLimit(1)
                    if let track = player.current {
                        QualityBadge(track: track)
                    }
                }
            }
            Spacer(minLength: 4)
            Menu {
                if let track = player.current {
                    Button {
                        library.toggleFavorite(track)
                        Haptics.success()
                    } label: {
                        Label(track.favorite ? "Hapus dari Favorit" : "Sukai Lagu", systemImage: track.favorite ? "heart.slash" : "heart")
                    }
                    Button {
                        showInfo = true
                    } label: {
                        Label("Info Lagu", systemImage: "info.circle")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(AM.secondary)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            PlayerIconButton(symbol: "shuffle", size: 18, weight: .semibold, active: player.shuffle) {
                player.toggleShuffle()
            }
            .symbolEffect(.bounce, value: player.shuffle)
            Spacer()
            PlayerIconButton(symbol: "backward.fill", size: 27, weight: .medium) {
                player.previous()
            }
            Spacer()
            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 74, height: 74)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .offset(x: player.isPlaying ? 0 : 1.5)
                }
            }
            .buttonStyle(.tactile)
            .accessibilityLabel(player.isPlaying ? "Jeda" : "Putar")
            Spacer()
            PlayerIconButton(symbol: "forward.fill", size: 27, weight: .medium) {
                player.next()
            }
            Spacer()
            PlayerIconButton(
                symbol: player.repeatMode.symbol,
                size: 18,
                weight: .semibold,
                active: player.repeatMode != .off
            ) {
                player.cycleRepeat()
            }
            .symbolEffect(.bounce, value: player.repeatMode)
        }
        .padding(.horizontal, 4)
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AM.tertiary)
            Slider(value: $player.volume, in: 0...1)
                .tint(.white)
                .controlSize(.mini)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AM.tertiary)
        }
        .padding(.horizontal, 2)
    }

    private var bottomRow: some View {
        HStack {
            PlayerIconButton(symbol: "quote.bubble", size: 19, weight: .regular) {
                showLyrics = true
            }
            .accessibilityLabel("Lirik")
            Spacer()
            PlayerIconButton(symbol: "slider.horizontal.3", size: 20, weight: .regular) {
                Haptics.impact(.light)
                showDSP = true
            }
            .symbolEffect(.bounce, value: showDSP)
            .accessibilityLabel("Equalizer dan efek")
            Spacer()
            PlayerIconButton(symbol: "list.bullet", size: 20, weight: .regular) {
                showQueue = true
            }
            .accessibilityLabel("Antrean")
        }
        .padding(.horizontal, 26)
        .sheet(isPresented: $showDSP) {
            DSPSheet(eq: player.eqStore)
                .environmentObject(player)
                .presentationDetents([.fraction(0.72), .large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
                .environmentObject(player)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(28)
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showInfo) {
            if let track = player.current {
                TrackInfoSheet(track: track)
                    .environmentObject(library)
                    .presentationDetents([.medium, .large])
                    .presentationCornerRadius(28)
                    .presentationBackground(.ultraThinMaterial)
            }
        }
        .fullScreenCover(isPresented: $showLyrics) {
            if let track = player.current {
                LyricsView(track: track).environmentObject(player).id(track.id)
            }
        }
    }

    // MARK: Drag

    private var dragCatchArea: some View {
        Color.clear
            .frame(
                width: container.width,
                height: max(0, contentTop + 76)
            )
            .contentShape(Rectangle())
            .gesture(morphGesture)
            .allowsHitTesting(morph > 0.4)
    }

    private var morphGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                let now = CACurrentMediaTime()
                let travel = max(1, screen.height - miniRect.minY)

                if !isDragging {
                    isDragging = true
                    // Anchor to the live on-screen value, not the target the
                    // last spring was heading for — that is what makes a
                    // second grab mid-flight continuous.
                    grabMorph = animator.value
                    animator.grab()
                    grabTranslation = value.translation.height
                    lastDragTranslation = value.translation.height
                    lastDragTime = now
                    dragVelocity = 0
                    Haptics.impact(.soft, intensity: 0.7)
                }

                if lastDragTime > 0 {
                    let dt = max(0.001, now - lastDragTime)
                    let delta = value.translation.height - lastDragTranslation
                    dragVelocity = dragVelocity * 0.72 + (delta / CGFloat(dt)) * 0.28
                }
                lastDragTranslation = value.translation.height
                lastDragTime = now

                var progress = grabMorph - (value.translation.height - grabTranslation) / travel
                if progress > 1 {
                    progress = 1 + pow(progress - 1, 0.72) * 0.26
                } else if progress < 0 {
                    progress = -pow(-progress, 0.72) * 0.26
                }
                animator.track(progress)
            }
            .onEnded { value in
                isDragging = false
                let travel = max(1, screen.height - miniRect.minY)
                let projected = animator.value - value.predictedEndTranslation.height / travel
                let fastDown = dragVelocity > 900 && animator.value < 0.75
                let fastUp = dragVelocity < -900 && animator.value > 0.25
                let target: CGFloat = fastDown ? 0 : (fastUp ? 1 : (projected > 0.48 ? 1 : 0))
                settle(to: target)
            }
    }

    // MARK: Settle

    private func expand() {
        Haptics.impact(.light, intensity: 0.6)
        settle(to: 1)
    }

    private func collapse() {
        settle(to: 0)
    }

    private func settle(to target: CGFloat) {
        let travel = max(1, screen.height - miniRect.minY)
        let velocity = -dragVelocity / travel
        withAnimation(nil) {
            player.isExpanded = target > 0.5
        }
        animator.animate(to: target, velocity: velocity)
        if target > 0.5 {
            Haptics.impact(.medium, intensity: 0.8)
        } else {
            Haptics.impact(.light, intensity: 0.6)
        }
    }
}

// MARK: - Player icon button

struct PlayerIconButton: View {
    var symbol: String
    var size: CGFloat
    var weight: Font.Weight = .regular
    var active: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(active ? AM.red : Color.white.opacity(0.92))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.tactile)
    }
}

// MARK: - Geometry helper

func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat {
    a + (b - a) * t
}

func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
    CGRect(
        x: lerp(a.minX, b.minX, t),
        y: lerp(a.minY, b.minY, t),
        width: lerp(a.width, b.width, t),
        height: lerp(a.height, b.height, t)
    )
}

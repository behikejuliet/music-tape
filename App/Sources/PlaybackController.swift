import AVFoundation
import MediaPlayer
import UIKit
import Combine

// MARK: - PlaybackController

final class PlaybackController: ObservableObject {

    // Published state the UI renders.
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index: Int = 0
    @Published private(set) var current: Track?
    @Published private(set) var isPlaying = false
    @Published var isExpanded = false
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var shuffle = false
    @Published var errorMessage: String?
    @Published var volume: Double {
        didSet {
            engine.setVolume(volume)
            UserDefaults.standard.set(volume, forKey: Self.volumeKey)
        }
    }

    let engine = AudioEngineService()
    let analyzer = AudioAnalyzer()
    let eqStore = EQStore()

    private let library: LibraryStore
    private var originalQueue: [Track] = []
    private var ticker: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private static let volumeKey = "musictape.volume.v1"

    init(library: LibraryStore) {
        self.library = library
        let stored = UserDefaults.standard.object(forKey: Self.volumeKey) as? Double
        volume = stored ?? 0.85

        engine.onSpectrum = { [weak self] buffer in
            self?.analyzer.process(buffer)
        }
        engine.onFinish = { [weak self] in
            self?.handleTrackFinished()
        }
        engine.setVolume(volume)
        engine.apply(eqStore.settings)

        eqStore.$settings
            .dropFirst()
            .sink { [weak self] settings in
                self?.engine.apply(settings)
            }
            .store(in: &cancellables)

        configureSession()
        configureRemoteCommands()
        observeSystemEvents()
    }

    deinit {
        ticker?.invalidate()
    }

    // MARK: Queue

    var hasQueue: Bool { !queue.isEmpty }
    var duration: Double { engine.duration > 0 ? engine.duration : (current?.duration ?? 0) }
    var elapsed: Double { engine.currentTime }
    var hasNext: Bool { repeatMode == .all || index + 1 < queue.count }
    var hasPrevious: Bool { index > 0 }

    /// Tapping a row plays that row *in place*: the album keeps its order, so
    /// "next" from track 7 is track 8, not track 1. Apple Music behaves this
    /// way and rotating the queue here would silently rewrite the album.
    func play(_ track: Track, in context: [Track]) {
        let list = context.isEmpty ? [track] : context
        originalQueue = list
        if shuffle {
            queue = [track] + list.filter { $0.id != track.id }.shuffled()
            index = 0
        } else {
            queue = list
            index = list.firstIndex(where: { $0.id == track.id }) ?? 0
        }
        loadCurrent(autoplay: true)
    }

    func playQueue(_ tracks: [Track], startAt position: Int = 0) {
        guard !tracks.isEmpty else { return }
        originalQueue = tracks
        queue = shuffle ? shuffledQueue() : tracks
        index = shuffle ? 0 : max(0, min(position, tracks.count - 1))
        if shuffle, position > 0, position < tracks.count {
            let chosen = tracks[position]
            if let current = queue.firstIndex(where: { $0.id == chosen.id }) {
                queue.swapAt(0, current)
            }
        }
        loadCurrent(autoplay: true)
    }

    private func shuffledQueue() -> [Track] {
        originalQueue.shuffled()
    }

    func toggleShuffle() {
        shuffle.toggle()
        Haptics.tick()
        guard let current else { return }
        if shuffle {
            queue = [current] + originalQueue.filter { $0.id != current.id }.shuffled()
        } else {
            queue = originalQueue
        }
        index = queue.firstIndex(where: { $0.id == current.id }) ?? 0
    }

    func cycleRepeat() {
        repeatMode.advance()
        Haptics.tick()
    }

    // MARK: Transport

    func togglePlayPause() {
        if current == nil {
            if !queue.isEmpty { loadCurrent(autoplay: true) }
            return
        }
        if isPlaying {
            engine.pause()
            isPlaying = false
            Haptics.impact(.light)
        } else {
            do {
                try engine.play()
                isPlaying = true
                Haptics.impact(.medium)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        updateNowPlaying()
    }

    func next() {
        advance(auto: false)
    }

    /// Jump to an absolute queue position (used by the queue sheet).
    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        index = position
        loadCurrent(autoplay: true)
    }

    func previous() {
        if engine.currentTime > 3 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        if index > 0 {
            index -= 1
        } else if repeatMode == .all {
            index = queue.count - 1
        } else {
            seek(to: 0)
            return
        }
        loadCurrent(autoplay: true)
    }

    func seek(to seconds: Double) {
        engine.seek(to: seconds)
        updateNowPlaying()
    }

    func seek(toProgress fraction: Double) {
        guard duration > 0 else { return }
        seek(to: duration * max(0, min(1, fraction)))
    }

    private func advance(auto: Bool) {
        guard !queue.isEmpty else { return }
        if auto, repeatMode == .one {
            engine.seek(to: 0)
            if !engine.isPlaying { try? engine.play() }
            isPlaying = true
            updateNowPlaying()
            return
        }
        if index + 1 < queue.count {
            index += 1
            loadCurrent(autoplay: true)
        } else if repeatMode == .all {
            index = 0
            loadCurrent(autoplay: true)
        } else if auto {
            isPlaying = false
            engine.pause()
            engine.seek(to: 0)
            updateNowPlaying()
        }
    }

    private func handleTrackFinished() {
        advance(auto: true)
    }

    private func loadCurrent(autoplay: Bool) {
        guard queue.indices.contains(index) else { return }
        let track = queue[index]
        current = track
        analyzer.reset()

        guard let url = library.resolveURL(for: track) else {
            errorMessage = "File “\(track.fileName)” tidak bisa dijangkau. Impor ulang foldernya."
            isPlaying = false
            return
        }

        do {
            try engine.load(url: url)
            engine.apply(eqStore.settings)
            if autoplay {
                try engine.play()
                isPlaying = true
            }
            startTicker()
            updateNowPlaying()
        } catch {
            errorMessage = error.localizedDescription
            isPlaying = false
        }
    }

    func stop() {
        engine.pause()
        isPlaying = false
        updateNowPlaying()
    }

    // MARK: Clock

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.updateNowPlaying()
            }
        }
    }

    // MARK: Now Playing / remote

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            errorMessage = "Sesi audio gagal: \(error.localizedDescription)"
        }
    }

    private func updateNowPlaying() {
        guard let track = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: engine.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false
        ]
        if let artwork = ArtworkStore.shared.image(for: track.artworkKey) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        _ = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }
        _ = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }
        _ = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        _ = center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        _ = center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        _ = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let target = event.positionTime
            Task { @MainActor in self?.seek(to: target) }
            return .success
        }
    }

    private func observeSystemEvents() {
        _ = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began:
                    self.engine.handleInterruptionBegan()
                    self.isPlaying = false
                case .ended:
                    try? AVAudioSession.sharedInstance().setActive(true)
                    self.updateNowPlaying()
                @unknown default:
                    break
                }
            }
        }

        _ = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
            guard reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.togglePlayPause()
            }
        }
    }
}

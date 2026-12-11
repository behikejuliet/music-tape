import AVFoundation
import MediaPlayer
import UIKit
import Combine
import SwiftUI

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
    @Published var transition = TransitionSettings() {
        didSet {
            engine.setTransition(transition)
            if let data = try? JSONEncoder().encode(transition) {
                UserDefaults.standard.set(data, forKey: Self.transitionKey)
            }
            prepareUpcoming()
        }
    }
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
    private var loadedTrackID: UUID?
    private var ticker: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private static let volumeKey = "musictape.volume.v1"
    private static let queueKey = "musictape.queue.v1"
    private static let transitionKey = "musictape.transition.v1"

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
        engine.onTransition = { [weak self] key in self?.adoptTransition(key: key) }
        engine.onPreparationError = { [weak self] message in self?.errorMessage = message }
        engine.onPlaybackError = { [weak self] message in
            guard let self else { return }
            self.isPlaying = false
            self.loadedTrackID = nil
            self.errorMessage = message
            self.updateNowPlaying()
        }
        if let data = UserDefaults.standard.data(forKey: Self.transitionKey),
           let saved = try? JSONDecoder().decode(TransitionSettings.self, from: data) {
            transition = saved
        }
        engine.setTransition(transition)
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
        restoreQueue()
    }

    deinit {
        ticker?.invalidate()
    }

    // MARK: Queue

    var hasQueue: Bool { !queue.isEmpty }
    var duration: Double {
        guard current != nil, loadedTrackID == current?.id else { return current?.duration ?? 0 }
        return engine.duration > 0 ? engine.duration : (current?.duration ?? 0)
    }
    var elapsed: Double { current != nil && loadedTrackID == current?.id ? engine.currentTime : 0 }
    var hasNext: Bool { repeatMode == .all || index + 1 < queue.count }
    var hasPrevious: Bool { index > 0 }

    /// Tapping a row plays that row *in place*: the album keeps its order, so
    /// "next" from track 7 is track 8, not track 1. Apple Music behaves this
    /// way and rotating the queue here would silently rewrite the album.
    func play(_ track: Track, in context: [Track]) {
        let list = context.isEmpty ? [track] : context
        originalQueue = list
        if shuffle {
            var rest = list
            if let chosen = rest.firstIndex(where: { $0.id == track.id }) { rest.remove(at: chosen) }
            queue = [track] + rest.shuffled()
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
        engine.synchronizeTransitions()
        shuffle.toggle()
        Haptics.tick()
        guard current != nil, index + 1 < queue.count else { return }
        if shuffle {
            let start = index + 1
            queue.replaceSubrange(start..<queue.count, with: queue[start...].shuffled())
        }
        saveQueue()
    }

    func playNext(_ track: Track) {
        engine.synchronizeTransitions()
        guard current != nil, queue.indices.contains(index) else { play(track, in: [track]); return }
        queue.insert(track, at: index + 1)
        saveQueue()
    }

    func enqueue(_ track: Track) {
        engine.synchronizeTransitions()
        guard current != nil, queue.indices.contains(index) else { play(track, in: [track]); return }
        queue.append(track)
        saveQueue()
    }

    func removeUpcoming(at offsets: IndexSet) {
        engine.synchronizeTransitions()
        let start = index + 1
        guard start <= queue.count else { return }
        let upcoming = QueueOperations.removing(Array(queue[start...]), offsets: offsets)
        queue.replaceSubrange(start..<queue.count, with: upcoming)
        saveQueue()
    }

    func moveUpcoming(from offsets: IndexSet, to destination: Int) {
        engine.synchronizeTransitions()
        let start = index + 1
        guard start <= queue.count else { return }
        let upcoming = QueueOperations.moving(Array(queue[start...]), offsets: offsets, destination: destination)
        queue.replaceSubrange(start..<queue.count, with: upcoming)
        saveQueue()
    }

    func clearUpcoming() {
        engine.synchronizeTransitions()
        guard index + 1 < queue.count else { return }
        queue.removeSubrange((index + 1)..<queue.count)
        saveQueue()
    }

    func cycleRepeat() {
        engine.synchronizeTransitions()
        repeatMode.advance()
        Haptics.tick()
        saveQueue()
    }

    // MARK: Transport

    func togglePlayPause() {
        if current == nil {
            if !queue.isEmpty { loadCurrent(autoplay: true) }
            return
        }
        if loadedTrackID != current?.id {
            loadCurrent(autoplay: true)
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
        saveQueue()
    }

    func next() {
        engine.synchronizeTransitions()
        advance(auto: false)
    }

    /// Jump to an absolute queue position (used by the queue sheet).
    func jump(to position: Int) {
        guard queue.indices.contains(position) else { return }
        index = position
        loadCurrent(autoplay: true)
    }

    func previous() {
        engine.synchronizeTransitions()
        if elapsed > 3 {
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
        engine.synchronizeTransitions()
        guard seconds.isFinite, loadedTrackID == current?.id, current != nil else { return }
        engine.seek(to: seconds)
        updateNowPlaying()
        saveQueue()
    }

    func seek(toProgress fraction: Double) {
        guard duration > 0 else { return }
        seek(to: duration * max(0, min(1, fraction)))
    }

    private func advance(auto: Bool) {
        guard !queue.isEmpty else { return }
        if auto, repeatMode == .one {
            engine.seek(to: 0)
            do {
                if !engine.isPlaying { try engine.play() }
                isPlaying = true
            } catch {
                isPlaying = false
                errorMessage = error.localizedDescription
            }
            updateNowPlaying()
            saveQueue()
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
            saveQueue()
        }
    }

    private func handleTrackFinished() {
        advance(auto: true)
    }

    private func loadCurrent(autoplay: Bool, persist: Bool = true) {
        guard queue.indices.contains(index) else { return }
        let track = queue[index]
        current = track
        loadedTrackID = nil
        analyzer.reset()

        guard let url = library.resolveURL(for: track) else {
            engine.pause()
            errorMessage = "File “\(track.fileName)” tidak bisa dijangkau. Impor ulang foldernya."
            isPlaying = false
            updateNowPlaying()
            if persist { saveQueue() }
            return
        }

        do {
            try engine.load(url: url)
            loadedTrackID = track.id
            engine.apply(eqStore.settings)
            if autoplay {
                try engine.play()
                isPlaying = true
            } else {
                isPlaying = false
            }
            startTicker()
            updateNowPlaying()
            if persist { saveQueue() }
        } catch {
            loadedTrackID = nil
            errorMessage = error.localizedDescription
            isPlaying = false
            updateNowPlaying()
            if persist { saveQueue() }
        }
    }

    func stop() {
        engine.pause()
        isPlaying = false
        updateNowPlaying()
        saveQueue()
    }

    private func saveQueue() {
        guard current != nil, queue.indices.contains(index) else { return }
        prepareUpcoming()
        let snapshot = QueueSnapshot(trackIDs: queue.map(\.id), index: index,
                                     position: loadedTrackID == current?.id ? engine.currentTime : 0,
                                     repeatMode: repeatMode)
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: Self.queueKey)
        }
    }

    private func prepareUpcoming() {
        guard current != nil, loadedTrackID == current?.id else {
            engine.prepareNext(url: nil)
            return
        }
        let nextIndex: Int?
        if repeatMode == .one { nextIndex = index }
        else if index + 1 < queue.count { nextIndex = index + 1 }
        else if repeatMode == .all && !queue.isEmpty { nextIndex = 0 }
        else { nextIndex = nil }
        let url = nextIndex.flatMap { library.resolveURL(for: queue[$0]) }
        let key = nextIndex.map { transitionKey(at: $0) }
        engine.prepareNext(url: url, key: key)
    }

    private func transitionKey(at position: Int) -> String {
        "\(position):\(queue[position].id.uuidString)"
    }

    private func adoptTransition(key: String) {
        guard let destination = queue.indices.first(where: { transitionKey(at: $0) == key }) else {
            engine.stop()
            loadedTrackID = nil
            isPlaying = false
            errorMessage = "Antrean berubah saat transisi. Pilih ulang lagu."
            updateNowPlaying()
            return
        }
        index = destination
        current = queue[destination]
        loadedTrackID = current?.id
        analyzer.reset()
        isPlaying = true
        updateNowPlaying()
        saveQueue()
    }

    private func restoreQueue() {
        guard let data = UserDefaults.standard.data(forKey: Self.queueKey),
              let snapshot = try? JSONDecoder().decode(QueueSnapshot.self, from: data),
              snapshot.trackIDs.indices.contains(snapshot.index) else { return }
        guard let restored = snapshot.restored(available: Set(library.tracks.map(\.id))) else {
            errorMessage = "Lagu terakhir tidak lagi ada di perpustakaan. Pilih lagu lain."
            return
        }
        queue = restored.ids.compactMap { library.track(id: $0) }
        originalQueue = queue
        index = restored.index
        let selected = queue[index]
        repeatMode = snapshot.repeatMode
        // Do not overwrite the saved position with zero while loading. If the
        // file is temporarily unavailable, leave the snapshot intact for retry.
        loadCurrent(autoplay: false, persist: false)
        if loadedTrackID == selected.id {
            engine.seek(to: snapshot.position.isFinite ? snapshot.position : 0)
            updateNowPlaying()
            saveQueue()
        }
        if queue.count < snapshot.trackIDs.count {
            errorMessage = "Sebagian lagu antrean tidak lagi ada di perpustakaan."
        }
    }

    // MARK: Clock

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.updateNowPlaying()
                self.saveQueue()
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
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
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
                    self.updateNowPlaying()
                    self.saveQueue()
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

import AVFoundation

/// A streaming deck. All scheduling/state lives on main; Vorbis reads/seeks are
/// serialized on decodeQueue. No file I/O or decoding runs in render callbacks.
final class AudioDeck {
    final class Asset {
        let file: AVAudioFile?
        let vorbis: VorbisDecoder?
        let format: AVAudioFormat
        let duration: Double

        init(url: URL) throws {
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw AudioEngineService.EngineError.unsupported(url.lastPathComponent)
            }
            if let handle = try? AVAudioFile(forReading: url) {
                file = handle
                vorbis = nil
                format = handle.processingFormat
                duration = Double(handle.length) / format.sampleRate
            } else if let decoder = VorbisDecoder(url: url),
                      let decodedFormat = AVAudioFormat(standardFormatWithSampleRate: decoder.sampleRate,
                                                       channels: AVAudioChannelCount(decoder.channels)) {
                file = nil
                vorbis = decoder
                format = decodedFormat
                duration = decoder.duration
            } else {
                throw AudioEngineService.EngineError.unsupported(url.lastPathComponent)
            }
            guard duration.isFinite, duration > 0, format.sampleRate > 0,
                  (1...8).contains(Int(format.channelCount)) else {
                throw AudioEngineService.EngineError.unsupported(url.lastPathComponent)
            }
        }
    }

    let player = AVAudioPlayerNode()
    private let converter = AVAudioMixerNode()
    private unowned let engine: AVAudioEngine
    private let decodeQueue = DispatchQueue(label: "dev.zakif.musictape.deck", qos: .userInitiated)
    private var asset: Asset?
    private var generation = 0
    private var pending = 0
    private var reading = false
    private var ended = false
    private var wantsPlay = false
    private var base: Double = 0
    private var pausedPosition: Double = 0
    private(set) var ready = false
    private(set) var finished = false
    var onFinish: (() -> Void)?
    var onReady: (() -> Void)?
    var onFailure: ((String) -> Void)?

    var duration: Double { asset?.duration ?? 0 }
    var sampleRate: Double { asset?.format.sampleRate ?? 48_000 }
    var isPlaying: Bool { wantsPlay }

    init(engine: AVAudioEngine, destination: AVAudioMixerNode, bus: AVAudioNodeBus, format: AVAudioFormat) {
        self.engine = engine
        engine.attach(player)
        engine.attach(converter)
        // Only the player -> converter connection changes for a new file. Both
        // converters feed fixed stereo buses; the DSP graph is never rebuilt.
        engine.connect(player, to: converter, format: format)
        engine.connect(converter, to: destination, fromBus: 0, toBus: bus, format: format)
    }

    func load(_ asset: Asset) {
        clear()
        self.asset = asset
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: converter, format: asset.format)
        schedule(from: 0)
    }

    func clear() {
        generation += 1
        wantsPlay = false
        player.stop()
        player.volume = 1
        asset = nil
        ready = false
        finished = false
        reading = false
        pending = 0
        ended = false
        base = 0
        pausedPosition = 0
    }

    private func schedule(from seconds: Double) {
        guard let asset else { return }
        base = seconds
        pausedPosition = seconds
        finished = false
        if let file = asset.file {
            let first = AVAudioFramePosition(seconds * sampleRate)
            let token = generation
            // Multiple segments cover files longer than UInt32.max frames.
            var cursor = first
            while cursor < file.length {
                let count = AVAudioFrameCount(min(file.length - cursor, Int64(UInt32.max)))
                let last = cursor + Int64(count) >= file.length
                player.scheduleSegment(file, startingFrame: cursor, frameCount: count, at: nil,
                                       completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    guard last else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == token else { return }
                        self.finished = true
                        self.onFinish?()
                    }
                }
                cursor += Int64(count)
            }
            ready = true
            onReady?()
        } else if let decoder = asset.vorbis {
            let token = generation
            reading = true
            decodeQueue.async { [weak self] in
                let ok = decoder.seek(toFrame: Int64(seconds * decoder.sampleRate))
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.reading = false
                    if !ok {
                        self.ended = true
                        self.finished = true
                        self.wantsPlay = false
                        self.onFailure?("Posisi OGG tidak dapat dibaca. Impor ulang file.")
                        return
                    }
                    self.fillVorbis()
                }
            }
        }
    }

    private func fillVorbis() {
        guard !reading, !ended, pending < 4, let decoder = asset?.vorbis else { return }
        reading = true
        let token = generation
        decodeQueue.async { [weak self] in
            let buffer = decoder.readBuffer(frames: 16_384)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.reading = false
                guard let buffer, buffer.frameLength > 0 else {
                    self.ended = true
                    if !self.ready && self.pending == 0 {
                        self.finished = true
                        self.wantsPlay = false
                        self.onFailure?("Audio OGG tidak dapat didekode. Impor ulang file.")
                        return
                    }
                    if self.pending > 0 { self.markReady() }
                    self.finishIfDrained()
                    return
                }
                self.pending += 1
                self.player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == token else { return }
                        self.pending = max(0, self.pending - 1)
                        self.fillVorbis()
                        self.finishIfDrained()
                    }
                }
                if self.pending >= 3 { self.markReady() }
                self.fillVorbis()
            }
        }
    }

    private func markReady() {
        guard !ready else { return }
        ready = true
        if wantsPlay { player.play() }
        onReady?()
    }

    private func finishIfDrained() {
        guard ended, pending == 0, !finished else { return }
        finished = true
        onFinish?()
    }

    func play(at time: AVAudioTime? = nil) {
        wantsPlay = true
        if ready { player.play(at: time) }
    }

    func pause() {
        pausedPosition = currentTime
        wantsPlay = false
        player.pause()
    }

    var currentTime: Double {
        guard wantsPlay else { return min(pausedPosition, duration) }
        guard let nodeTime = player.lastRenderTime,
              let time = player.playerTime(forNodeTime: nodeTime), time.sampleTime >= 0 else { return base }
        return min(duration, max(base, base + Double(time.sampleTime) / time.sampleRate))
    }

    /// Translate a file position to the engine's host clock, not a UI timer.
    func hostTime(at position: Double) -> AVAudioTime? {
        guard let node = player.lastRenderTime, node.isHostTimeValid,
              let time = player.playerTime(forNodeTime: node), time.sampleRate > 0 else { return nil }
        let remaining = position - (base + Double(time.sampleTime) / time.sampleRate)
        guard remaining > 0.03 else { return nil }
        return AVAudioTime(hostTime: node.hostTime + AVAudioTime.hostTime(forSeconds: remaining))
    }

    func seek(to seconds: Double) {
        guard asset != nil, seconds.isFinite else { return }
        let resume = wantsPlay
        generation += 1
        player.stop()
        ready = false
        pending = 0
        ended = false
        reading = false
        let target = max(0, min(seconds, max(0, duration - 0.01)))
        schedule(from: target)
        wantsPlay = resume
        if resume && ready { player.play() }
    }
}

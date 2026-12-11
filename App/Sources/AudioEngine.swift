import AVFoundation
import AudioToolbox
import MediaPlayer

// MARK: - AudioEngineService

/// AVAudioEngine graph:
///
///     player ──(file format)──> preMixer ──(48 kHz stereo)──> EQ(11) ──> reverb
///        ──> delay ──> peak limiter ──> mainMixer ──> output
///
/// The pre-mixer exists for one reason: it converts *any* file format (mono,
/// 96 kHz, 24-bit FLAC, Vorbis float) into one canonical processing format, so
/// no effect unit is ever handed a sample rate it refuses. The 10-band EQ plus
/// a dedicated low shelf live in one AVAudioUnitEQ; the limiter holds the
/// automatic pre-gain that protects the bass boost from clipping.
final class AudioEngineService {

    enum EngineError: LocalizedError {
        case unsupported(String)
        case engineFailed(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let name): return "Format tidak didukung: \(name)"
            case .engineFailed(let reason): return "Audio engine gagal: \(reason)"
            }
        }
    }

    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let preMixer = AVAudioMixerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 11)
    private let reverb = AVAudioUnitReverb()
    private let delay = AVAudioUnitDelay()
    private let limiter: AVAudioUnitEffect
    private var tapInstalled = false
    private let preMeter = AudioLevelMeter()
    private let postMeter = AudioLevelMeter()

    private(set) var processingFormat: AVAudioFormat
    private(set) var duration: Double = 0
    private(set) var sampleRate: Double = 44_100

    private var file: AVAudioFile?
    private let preloadQueue = DispatchQueue(label: "dev.zakif.musictape.preload", qos: .userInitiated)
    private var preloadGeneration = 0
    private var preloadTarget: URL?
    private var preloaded: (url: URL, file: AVAudioFile)?
    private var vorbis: VorbisDecoder?
    private var oggQueue = DispatchQueue(label: "dev.zakif.musictape.ogg", qos: .userInitiated)
    private var oggTimer: DispatchSourceTimer?
    private var oggPending = 0
    private var oggFinished = false
    private var base: Double = 0
    private var generation = 0
    private var loaded = false

    var onFinish: (() -> Void)?
    var onSpectrum: ((AVAudioPCMBuffer) -> Void)?

    var isPlaying: Bool { player.isPlaying }

    init() {
        let sessionRate = AVAudioSession.sharedInstance().sampleRate
        let rate = sessionRate >= 44_100 ? sessionRate : 48_000
        processingFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
            ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

        limiter = AudioEngineService.makeLimiter()
        buildGraph()
        configureEQ()
    }

    // MARK: Graph

    private static func makeLimiter() -> AVAudioUnitEffect {
        let description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        return AVAudioUnitEffect(audioComponentDescription: description)
    }

    private func buildGraph() {
        engine.attach(player)
        engine.attach(preMixer)
        engine.attach(eq)
        engine.attach(reverb)
        engine.attach(delay)
        engine.attach(limiter)

        let format = processingFormat
        engine.connect(preMixer, to: eq, format: format)
        engine.connect(eq, to: reverb, format: format)
        engine.connect(reverb, to: delay, format: format)
        engine.connect(delay, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)

        engine.prepare()
    }

    private func configureEQ() {
        let frequencies: [Float] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]
        for index in 0..<10 {
            let band = eq.bands[index]
            band.filterType = .parametric
            band.frequency = frequencies[index]
            band.bandwidth = 1.0
            band.gain = 0
            band.bypass = false
        }
        let shelf = eq.bands[10]
        shelf.filterType = .lowShelf
        shelf.frequency = 80
        shelf.bandwidth = 1.0
        shelf.gain = 0
        shelf.bypass = false
        eq.globalGain = 0

        reverb.loadFactoryPreset(.mediumHall)
        reverb.wetDryMix = 0
        delay.delayTime = 0.12
        delay.feedback = 12
        delay.lowPassCutoff = 8_000
        delay.wetDryMix = 0
    }

    func installTapIfNeeded() {
        guard !tapInstalled else { return }
        let mixer = engine.mainMixerNode
        let format = mixer.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        let preFormat = preMixer.outputFormat(forBus: 0)
        guard preFormat.sampleRate > 0, preFormat.channelCount > 0 else { return }
        preMixer.installTap(onBus: 0, bufferSize: 1_024, format: preFormat) { [weak self] buffer, _ in
            self?.preMeter.process(buffer)
        }
        mixer.installTap(onBus: 0, bufferSize: 1_024, format: format) { [weak self] buffer, _ in
            self?.postMeter.process(buffer)
            self?.onSpectrum?(buffer)
        }
        tapInstalled = true
    }

    func readLevels() -> (pre: AudioLevelMeter.Reading, post: AudioLevelMeter.Reading) {
        (preMeter.read(), postMeter.read())
    }

    func resetClipping() {
        preMeter.resetClip()
        postMeter.resetClip()
    }

    // MARK: Session

    func startEngineIfNeeded() throws {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
        } catch {
            throw EngineError.engineFailed(error.localizedDescription)
        }
    }

    // MARK: Loading

    /// Open the next native file off the main thread. This reduces loading work
    /// at the boundary but does not itself provide gapless playback.
    func prepareNext(url: URL?) {
        guard preloadTarget != url else { return }
        preloadGeneration += 1
        let token = preloadGeneration
        preloadTarget = url
        preloaded = nil
        guard let url else { return }
        preloadQueue.async { [weak self] in
            let handle = try? AVAudioFile(forReading: url)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.preloadGeneration == token,
                      self.preloadTarget == url, let handle else { return }
                self.preloaded = (url, handle)
            }
        }
    }

    func load(url: URL) throws {
        let prepared = preloaded?.url == url ? preloaded?.file : nil
        preloadGeneration += 1
        preloadTarget = nil
        preloaded = nil
        stop()
        generation += 1
        loaded = false
        file = nil
        vorbis = nil
        oggTimer?.cancel()
        oggTimer = nil
        oggPending = 0
        oggFinished = false

        if FileManager.default.fileExists(atPath: url.path), let handle = prepared ?? (try? AVAudioFile(forReading: url)) {
            file = handle
            let format = handle.processingFormat
            sampleRate = format.sampleRate
            duration = format.sampleRate > 0 ? Double(handle.length) / format.sampleRate : 0
            connectPlayer(format: format)
            loaded = true
            scheduleNative(from: 0)
        } else if let decoder = VorbisDecoder(url: url) {
            vorbis = decoder
            sampleRate = decoder.sampleRate
            duration = decoder.sampleRate > 0 ? Double(decoder.totalFrames) / decoder.sampleRate : 0
            let format = AVAudioFormat(
                standardFormatWithSampleRate: decoder.sampleRate,
                channels: AVAudioChannelCount(decoder.channels)
            ) ?? processingFormat
            connectPlayer(format: format)
            loaded = true
            base = 0
            startOggPump()
        } else {
            throw EngineError.unsupported(url.lastPathComponent)
        }

        try startEngineIfNeeded()
        installTapIfNeeded()
    }

    private func connectPlayer(format: AVAudioFormat) {
        player.stop()
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: preMixer, format: format)
    }

    private func scheduleNative(from seconds: Double) {
        guard let file else { return }
        let rate = file.processingFormat.sampleRate
        let total = file.length
        let startFrame = AVAudioFramePosition(max(0, seconds) * rate)
        guard startFrame < total else { return }
        let remaining = total - startFrame
        let frames = AVAudioFrameCount(min(remaining, AVAudioFramePosition(UInt32.max)))
        base = max(0, seconds)
        let token = generation
        player.scheduleSegment(
            file,
            startingFrame: startFrame,
            frameCount: frames,
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == token, self.loaded else { return }
                self.onFinish?()
            }
        }
    }

    // MARK: Vorbis streaming

    private func startOggPump() {
        // A second pump would double the decoded buffers and leak the first
        // dispatch source; seeking restarts the pump, so replace it outright.
        oggTimer?.cancel()
        oggTimer = nil

        let timer = DispatchSource.makeTimerSource(queue: oggQueue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(90), leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.pumpOgg() }
        timer.resume()
        oggTimer = timer
    }

    /// Keeps three decoded buffers in flight. Decoding is ~50x faster than
    /// realtime, so 270 ms of lookahead never starves the render thread.
    private func pumpOgg() {
        guard let decoder = vorbis else { return }
        while oggPending < 3 && !oggFinished {
            guard let buffer = decoder.readBuffer(frames: 8_192) else {
                oggFinished = true
                break
            }
            if buffer.frameLength == 0 {
                oggFinished = true
                break
            }
            oggPending += 1
            let token = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataRendered) { [weak self] _ in
                    DispatchQueue.main.async {
                        guard let self, self.generation == token else { return }
                        self.oggPending = max(0, self.oggPending - 1)
                        if self.oggFinished && self.oggPending == 0 {
                            self.onFinish?()
                        }
                    }
                }
            }
        }
    }

    // MARK: Transport

    func play() throws {
        try startEngineIfNeeded()
        player.play()
    }

    func pause() {
        player.pause()
    }

    func stop() {
        player.stop()
    }

    var currentTime: Double {
        guard loaded else { return 0 }
        guard let nodeTime = player.lastRenderTime,
              let playerTime = player.playerTime(forNodeTime: nodeTime) else {
            return min(base, duration)
        }
        let rate = playerTime.sampleRate > 0 ? playerTime.sampleRate : sampleRate
        let rendered = Double(playerTime.sampleTime) / rate
        return max(0, min(base + rendered, duration))
    }

    func seek(to seconds: Double) {
        guard loaded, duration > 0 else { return }
        let target = max(0, min(seconds, max(0, duration - 0.05)))
        let wasPlaying = player.isPlaying
        player.stop()
        generation += 1
        base = target

        if let vorbis {
            _ = vorbis.seek(toFrame: Int64(target * vorbis.sampleRate))
            oggPending = 0
            oggFinished = false
            startOggPump()
        } else {
            scheduleNative(from: target)
        }

        if wasPlaying { player.play() }
    }

    // MARK: DSP

    func apply(_ settings: EQSettings) {
        let bypass = settings.bypassEffects
        let loudness = bypass ? 0 : Float(settings.loudness / 100)
        for index in 0..<10 {
            let band = eq.bands[index]
            let compensation: Float = index == 0 ? 3 * loudness : (index == 9 ? 2 * loudness : 0)
            let gain = settings.isEnabled && !bypass ? Float(max(-12, min(12, settings.gains[index]))) : 0
            band.bypass = bypass || (!settings.isEnabled && compensation == 0)
            band.gain = max(-12, min(12, gain + compensation))
        }
        let shelf = eq.bands[10]
        shelf.bypass = bypass || !settings.isEnabled
        shelf.gain = Float(max(0, min(12, settings.bassBoost)))

        reverb.loadFactoryPreset(Self.preset(for: settings.reverbRoom))
        reverb.wetDryMix = bypass ? 0 : Float(max(0, min(100, settings.reverbMix)))
        delay.wetDryMix = bypass ? 0 : Float(max(0, min(30, settings.delayMix)))
        delay.feedback = Float(8 + settings.delayMix)

        applyLimiterPreGain(bypass ? 0 : Float(settings.limiterPreGain) - 3 * loudness)
        eq.globalGain = 0
    }

    private static func preset(for room: ReverbRoom) -> AVAudioUnitReverbPreset {
        switch room {
        case .smallRoom: return .smallRoom
        case .mediumHall: return .mediumHall
        case .cathedral: return .cathedral
        case .plate: return .plate
        }
    }

    /// `kLimiterParam_PreGain` is parameter 0 on Apple's AUPeakLimiter
    /// (1 is attack, 2 is decay — feeding dB into those would be nonsense).
    private func applyLimiterPreGain(_ decibels: Float) {
        let clamped = max(-24, min(6, decibels))
        AudioUnitSetParameter(
            limiter.audioUnit,
            AudioUnitParameterID(0),
            kAudioUnitScope_Global,
            0,
            clamped,
            0
        )
    }

    func setVolume(_ volume: Double) {
        engine.mainMixerNode.outputVolume = Float(max(0, min(1, volume)))
    }

    // MARK: Teardown

    func handleInterruptionBegan() {
        player.pause()
    }

    func handleRouteChange() {
        guard loaded else { return }
        let wasPlaying = player.isPlaying
        let position = currentTime
        engine.stop()
        do {
            try engine.start()
            seek(to: position)
            if wasPlaying { player.play() }
        } catch {
            return
        }
    }
}

import AVFoundation
import AudioToolbox
import MediaPlayer

// MARK: - AudioEngineService

/// AVAudioEngine graph:
///
///     two streaming decks -> stereo preMixer -> EQ(11) -> reverb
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
    private let preMixer = AVAudioMixerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 11)
    private let reverb = AVAudioUnitReverb()
    private let delay = AVAudioUnitDelay()
    private let limiter: AVAudioUnitEffect
    private var tapInstalled = false
    private let preMeter = AudioLevelMeter()
    private let postMeter = AudioLevelMeter()

    private(set) var processingFormat: AVAudioFormat
    var duration: Double { decks[active].duration }
    var sampleRate: Double { decks[active].sampleRate }
    private var decks: [AudioDeck] = []
    private var active = 0
    private var outgoing: Int?
    private var fadeStart: Double = 0
    private var fadeLength: Double = 0
    private var scheduledStart: Double?
    private var scheduledOverlap: Double = 0
    private var standbyKey: String?
    private var desiredNext: (url: URL, key: String)?
    private let preloadQueue = DispatchQueue(label: "dev.zakif.musictape.preload", qos: .userInitiated)
    private var preloadGeneration = 0
    private var transitionTimer: DispatchSourceTimer?
    private var loaded = false
    private var playing = false
    private var settings = EQSettings()
    private var appVolume: Double = 0.85
    private var dspTimer: Timer?
    private var appliedRoom: ReverbRoom = .mediumHall
    private var volumeObservation: NSKeyValueObservation?
    private var transitionSettings = TransitionSettings()

    var onFinish: (() -> Void)?
    var onSpectrum: ((AVAudioPCMBuffer) -> Void)?
    var onTransition: ((String) -> Void)?
    var onPreparationError: ((String) -> Void)?
    var onPlaybackError: ((String) -> Void)?

    var isPlaying: Bool { playing }

    init() {
        let sessionRate = AVAudioSession.sharedInstance().sampleRate
        let rate = sessionRate >= 44_100 ? sessionRate : 48_000
        processingFormat = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)
            ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

        limiter = AudioEngineService.makeLimiter()
        buildGraph()
        configureEQ()
        for index in decks.indices {
            decks[index].onFinish = { [weak self] in self?.deckFinished(index) }
            decks[index].onReady = { [weak self] in self?.serviceTransitions() }
            decks[index].onFailure = { [weak self] message in
                guard let self else { return }
                if index == self.active {
                    self.pause()
                    self.onPlaybackError?(message)
                } else {
                    self.onPreparationError?(message)
                }
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.serviceTransitions() }
        timer.resume()
        transitionTimer = timer
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in self?.smoothDSP() }
        }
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

        decks = [AudioDeck(engine: engine, destination: preMixer, bus: 0, format: format),
                 AudioDeck(engine: engine, destination: preMixer, bus: 1, format: format)]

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
        applyLimiterPreGain(0)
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

    func prepareNext(url: URL?, key: String? = nil) {
        let next = url.flatMap { url in key.map { (url: url, key: $0) } }
        guard desiredNext?.url != next?.url || desiredNext?.key != next?.key else { return }
        desiredNext = next
        invalidateStandby()
        prepareStandby()
    }

    private func invalidateStandby() {
        preloadGeneration += 1
        scheduledStart = nil
        standbyKey = nil
        if outgoing == nil { decks[1 - active].clear() }
    }

    private func prepareStandby() {
        guard outgoing == nil, let next = desiredNext, standbyKey == nil else { return }
        let token = preloadGeneration
        standbyKey = next.key
        preloadQueue.async { [weak self] in
            let result = Result { try AudioDeck.Asset(url: next.url) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.preloadGeneration == token, self.desiredNext?.key == next.key else { return }
                switch result {
                case .success(let asset):
                    self.decks[1 - self.active].load(asset)
                case .failure(let error):
                    self.onPreparationError?("Lagu berikutnya gagal disiapkan: \(error.localizedDescription)")
                }
            }
        }
    }

    func load(url: URL) throws {
        stop()
        loaded = false
        let asset = try AudioDeck.Asset(url: url)
        decks[active].load(asset)
        loaded = true
        try startEngineIfNeeded()
        installTapIfNeeded()
    }

    func setTransition(_ settings: TransitionSettings) {
        guard transitionSettings != settings else { return }
        serviceTransitions()
        transitionSettings = settings
        // A fade already audible finishes normally. A future start is rebuilt.
        if outgoing == nil {
            invalidateStandby()
            prepareStandby()
        }
    }

    private func serviceTransitions() {
        guard loaded, playing else { return }
        if let old = outgoing {
            let progress = fadeLength > 0 ? (decks[old].currentTime - fadeStart) / fadeLength : 1
            let gains = TransitionSettings.gains(progress: progress)
            decks[old].player.volume = gains.outgoing
            decks[active].player.volume = gains.incoming
            if progress >= 1 || decks[old].finished { finishFade() }
            return
        }
        if let start = scheduledStart {
            if decks[active].currentTime >= start { promoteStandby() }
            return
        }
        guard transitionSettings.mode != .off, standbyKey != nil,
              decks[1 - active].ready, !decks[1 - active].finished else { return }
        var overlap = transitionSettings.overlap(outgoing: duration, incoming: decks[1 - active].duration)
        if overlap > 0 { overlap = min(overlap, max(0, duration - currentTime - 0.15)) }
        let start = duration - overlap
        guard start - currentTime <= 1.5 else { return }
        // Never restart a device clock at a normal track boundary. Both players
        // are scheduled on the same engine host clock before the boundary.
        guard let when = decks[active].hostTime(at: start) else { return }
        scheduledStart = start
        scheduledOverlap = overlap
        decks[1 - active].player.volume = overlap > 0 ? 0 : 1
        decks[1 - active].play(at: when)
    }

    func synchronizeTransitions() { serviceTransitions() }

    private func promoteStandby() {
        guard let key = standbyKey, decks[1 - active].ready else { return }
        let old = active
        active = 1 - active
        fadeStart = scheduledStart ?? decks[old].duration
        fadeLength = scheduledOverlap
        scheduledStart = nil
        standbyKey = nil
        desiredNext = nil
        preloadGeneration += 1
        if fadeLength > 0 { outgoing = old }
        else { decks[old].clear(); decks[active].player.volume = 1 }
        onTransition?(key)
        serviceTransitions()
    }

    private func finishFade() {
        if let outgoing { decks[outgoing].clear() }
        outgoing = nil
        decks[active].player.volume = 1
        standbyKey = nil
        prepareStandby()
    }

    private func deckFinished(_ deck: Int) {
        guard loaded, playing else { return }
        if deck == outgoing { finishFade(); return }
        guard deck == active else { return }
        if scheduledStart != nil { promoteStandby(); return }
        // If a preload missed its deadline, fall back to an ordinary load. Do
        // not silently skip a missing file or claim an uninterrupted boundary.
        onFinish?()
    }

    // MARK: Transport

    func play() throws {
        guard loaded else { return }
        try startEngineIfNeeded()
        playing = true
        decks[active].play()
        if let outgoing { decks[outgoing].play() }
        serviceTransitions()
    }

    func pause() {
        serviceTransitions()
        playing = false
        decks[active].pause()
        if let outgoing { decks[outgoing].pause() }
        else if scheduledStart != nil {
            invalidateStandby()
            prepareStandby()
        }
    }

    func stop() {
        playing = false
        desiredNext = nil
        outgoing = nil
        invalidateStandby()
        decks.forEach { $0.clear() }
        loaded = false
    }

    var currentTime: Double {
        loaded ? decks[active].currentTime : 0
    }

    func seek(to seconds: Double) {
        guard loaded, seconds.isFinite else { return }
        if outgoing != nil { finishFade() }
        invalidateStandby()
        decks[active].seek(to: seconds)
        prepareStandby()
    }

    // MARK: DSP

    func apply(_ settings: EQSettings) {
        self.settings = settings
        if appliedRoom != settings.reverbRoom {
            appliedRoom = settings.reverbRoom
            reverb.loadFactoryPreset(Self.preset(for: settings.reverbRoom))
        }
        smoothDSP()
    }

    private func smoothDSP() {
        dspTimer?.invalidate()
        let systemVolume = Double(AVAudioSession.sharedInstance().outputVolume)
        let target = DSPProfile(settings: settings, volume: appVolume * systemVolume)
        let gains = eq.bands.map(\.gain)
        let preamp = eq.globalGain
        let wet = reverb.wetDryMix
        let echo = delay.wetDryMix
        let feedback = delay.feedback
        let volume = engine.mainMixerNode.outputVolume
        var step: Float = 0
        let timer = Timer(timeInterval: 0.01, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            step += 1
            let fraction = min(1, step / 8)
            for index in 0..<11 {
                self.eq.bands[index].bypass = false
                self.eq.bands[index].gain = gains[index] + (target.gains[index] - gains[index]) * fraction
            }
            self.eq.globalGain = preamp + (target.preamp - preamp) * fraction
            self.reverb.wetDryMix = wet + (target.reverb - wet) * fraction
            self.delay.wetDryMix = echo + (target.delay - echo) * fraction
            self.delay.feedback = feedback + (8 + target.delay - feedback) * fraction
            self.engine.mainMixerNode.outputVolume = volume + (Float(self.appVolume) - volume) * fraction
            if fraction >= 1 { timer.invalidate() }
        }
        dspTimer = timer
        RunLoop.main.add(timer, forMode: .common)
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
        appVolume = volume.isFinite ? max(0, min(1, volume)) : 0.85
        smoothDSP()
    }

    // MARK: Teardown

    func handleInterruptionBegan() {
        pause()
    }

    func handleRouteChange() {
        guard loaded else { return }
        serviceTransitions()
        let wasPlaying = playing
        let position = currentTime
        pause()
        engine.stop()
        do {
            try engine.start()
            seek(to: position)
            if wasPlaying { try play() }
        } catch {
            onPreparationError?("Rute audio gagal dipulihkan: \(error.localizedDescription)")
        }
    }

    deinit {
        transitionTimer?.cancel()
        dspTimer?.invalidate()
        volumeObservation?.invalidate()
    }
}

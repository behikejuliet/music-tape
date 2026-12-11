import AVFoundation

// Standalone macOS harness: only these dependencies are stubbed. The actual
// AudioDeck, AVAudioEngine, file decoder, mixers and PCM output run unchanged.
enum AudioEngineService {
    enum EngineError: Error { case unsupported(String) }
}
final class VorbisDecoder {
    let sampleRate: Double = 48_000
    let channels = 2
    let duration: Double = 0
    init?(url: URL) { return nil }
    func seek(toFrame: Int64) -> Bool { false }
    func readBuffer(frames: AVAudioFrameCount) -> AVAudioPCMBuffer? { nil }
}

@main
enum AudioDeckRenderingTests {
    static func makeFile(_ root: URL, name: String, level: Float, frames: AVAudioFrameCount,
                         rate: Double = 48_000, channels: AVAudioChannelCount = 2) throws -> URL {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(frames) { buffer.floatChannelData![channel][frame] = level }
        }
        let url = root.appendingPathComponent(name + ".caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("deck-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeFile(root, name: "first", level: 0.1, frames: 4_096)
        let second = try makeFile(root, name: "second", level: 0.2, frames: 4_096)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let engine = AVAudioEngine()
        let mixer = engine.mainMixerNode
        let a = AudioDeck(engine: engine, destination: mixer, bus: 0, format: format)
        let b = AudioDeck(engine: engine, destination: mixer, bus: 1, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        a.load(try AudioDeck.Asset(url: first))
        b.load(try AudioDeck.Asset(url: second))
        try engine.start()
        defer { engine.stop() }
        a.play()
        b.play(at: AVAudioTime(sampleTime: 4_096, atRate: 48_000))
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        var samples: [Float] = []
        for _ in 0..<16 {
            let status = try engine.renderOffline(512, to: buffer)
            precondition(status == .success, "Offline render failed: \(status)")
            samples.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
        precondition(samples.count == 8_192)
        for index in 512..<4_096 { precondition(abs(samples[index] - 0.1) < 0.001, "Outgoing PCM mismatch \(index)") }
        for index in 4_096..<7_680 { precondition(abs(samples[index] - 0.2) < 0.001, "Boundary gap at \(index)") }

        a.pause()
        b.pause()
        a.seek(to: 0)
        a.play()
        var result = try engine.renderOffline(512, to: buffer)
        precondition(result == .success && buffer.frameLength == 512)
        precondition(abs(buffer.floatChannelData![0][256] - 0.1) < 0.001)
        b.seek(to: 0)
        a.player.volume = 0.5
        b.player.volume = 0.5
        b.play()
        // Mixer input gain changes may ramp internally. Measure the settled
        // mix, not the first render quantum after changing both gains.
        for quantum in 0..<4 {
            result = try engine.renderOffline(512, to: buffer)
            precondition(result == .success)
            print("Mix quantum \(quantum): \(buffer.floatChannelData![0][256])")
        }
        let mixed = buffer.floatChannelData![0][256]
        precondition(abs(mixed - 0.15) < 0.001, "Two-deck settled mix mismatch: \(mixed); expected 0.15")
        a.clear()
        b.clear()
        precondition(!a.ready && !a.isPlaying && a.duration == 0)
        let mono = try makeFile(root, name: "mono44", level: 0.25, frames: 8_192, rate: 44_100, channels: 1)
        a.load(try AudioDeck.Asset(url: mono))
        a.play()
        result = try engine.renderOffline(512, to: buffer)
        precondition(result == .success)
        result = try engine.renderOffline(512, to: buffer)
        precondition(result == .success)
        precondition(abs(buffer.floatChannelData![0][256]) > 0.05, "Mono/sample-rate conversion silent")
        a.clear()
        do { _ = try AudioDeck.Asset(url: root.appendingPathComponent("missing.flac")); preconditionFailure("Missing file accepted") }
        catch { }
        print("AudioDeck real offline PCM: scheduled boundary, two-deck mixing, mono/rate conversion, seek, pause, clear and missing-file tests passed (native CAF; not iPhone runtime)")
    }
}

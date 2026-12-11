import AVFoundation
import Foundation

/// Sample-peak meter. The render callback never waits for the UI lock.
final class AudioLevelMeter {
    struct Reading {
        let decibels: Double
        let clipped: Bool
    }

    private let lock = NSLock()
    private var peak: Float = 0
    private var clipped = false

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        var maximum: Float = 0
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channels[channel]
            for frame in 0..<Int(buffer.frameLength) {
                maximum = max(maximum, abs(samples[frame]))
            }
        }
        guard lock.try() else { return }
        peak = max(peak, maximum)
        clipped = clipped || maximum >= 1
        lock.unlock()
    }

    func read() -> Reading {
        lock.lock()
        let value = peak
        let didClip = clipped
        peak = 0
        lock.unlock()
        return Reading(decibels: max(-60, 20 * log10(Double(max(value, 0.001)))), clipped: didClip)
    }

    func resetClip() {
        lock.lock()
        clipped = false
        lock.unlock()
    }
}

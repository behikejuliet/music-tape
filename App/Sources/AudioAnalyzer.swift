import AVFoundation
import Foundation

/// Real-time spectrum + bass energy for the visualiser and the fluid backdrop.
///
/// The tap runs on the audio render thread, so nothing here allocates after
/// `init`: buffers are preallocated, the FFT is a hand-rolled radix-2 written
/// for a fixed power-of-two size, and UI reads take a short lock. Reads happen
/// at display rate, writes at ~21 Hz, so the lock is effectively uncontended.
final class AudioAnalyzer {
    static let bandCount = 44

    private let fftSize = 2_048
    private let binCount = 1_024
    private let sampleRate: Double

    private var window: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var magnitudes: [Float]
    private var bands: [Float]
    private var freshBands: [Float]
    private var bass: Double = 0
    private var bassPeak: Double = 0.35
    private let lock = NSLock()

    // Log-spaced band edges (bin ranges), computed once.
    private var bandRanges: [(Int, Int)] = []

    init(sampleRate: Double = 48_000) {
        self.sampleRate = sampleRate
        window = [Float](repeating: 0, count: 2_048)
        real = [Float](repeating: 0, count: 2_048)
        imaginary = [Float](repeating: 0, count: 2_048)
        magnitudes = [Float](repeating: 0, count: 1_024)
        bands = [Float](repeating: 0, count: Self.bandCount)
        freshBands = [Float](repeating: 0, count: Self.bandCount)

        for index in 0..<2_048 {
            // Hann window.
            window[index] = 0.5 - 0.5 * cos(2 * .pi * Float(index) / Float(2_047))
        }
        buildBandRanges()
    }

    private func buildBandRanges() {
        let minHz = 40.0
        let maxHz = 16_000.0
        let nyquist = sampleRate / 2
        let binWidth = sampleRate / Double(fftSize)
        var ranges: [(Int, Int)] = []
        for band in 0..<Self.bandCount {
            let lowRatio = Double(band) / Double(Self.bandCount)
            let highRatio = Double(band + 1) / Double(Self.bandCount)
            let lowHz = minHz * pow(maxHz / minHz, lowRatio)
            let highHz = minHz * pow(maxHz / minHz, highRatio)
            let lowBin = max(1, min(binCount - 1, Int(lowHz / binWidth)))
            let highBin = max(lowBin + 1, min(binCount - 1, Int(highHz / binWidth)))
            _ = nyquist
            ranges.append((lowBin, highBin))
        }
        bandRanges = ranges
    }

    // MARK: Tap entry point

    func process(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let frames = Int(min(buffer.frameLength, AVAudioFrameCount(fftSize)))
        let source = channels[0]
        let second = buffer.format.channelCount > 1 ? channels[1] : nil

        for index in 0..<fftSize {
            let sample: Float
            if index < frames {
                sample = second.map { (source[index] + $0[index]) * 0.5 } ?? source[index]
            } else {
                sample = 0
            }
            real[index] = sample * window[index]
            imaginary[index] = 0
        }

        fft()

        var lowSum: Float = 0
        var lowCount = 0
        let bassBinLimit = max(2, Int(160.0 / (sampleRate / Double(fftSize))))
        for bin in 1..<binCount {
            let magnitude = sqrt(real[bin] * real[bin] + imaginary[bin] * imaginary[bin]) / Float(binCount)
            magnitudes[bin] = magnitude
            if bin <= bassBinLimit {
                lowSum += magnitude
                lowCount += 1
            }
        }

        // Auto-gain so quiet masters still move the backdrop.
        let rawBass = Double(lowCount > 0 ? lowSum / Float(lowCount) : 0)
        bassPeak = max(bassPeak * 0.995, max(rawBass, 0.02))
        let normalisedBass = min(1.0, rawBass / bassPeak)

        for (index, range) in bandRanges.enumerated() {
            var peak: Float = 0
            for bin in range.0..<range.1 {
                peak = max(peak, magnitudes[bin])
            }
            let db = 20 * log10(max(peak, 1e-6))
            let normalised = max(0, min(1, (db + 62) / 62))
            freshBands[index] = normalised
        }

        guard lock.try() else { return }
        for index in 0..<Self.bandCount {
            // Fast attack, slow release — the classic meter curve.
            let target = freshBands[index]
            let current = bands[index]
            bands[index] = target > current
                ? current + (target - current) * 0.55
                : current + (target - current) * 0.14
        }
        bass = bass + (normalisedBass - bass) * 0.35
        lock.unlock()
    }

    // MARK: UI reads

    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return bands
    }

    var bassEnergy: Double {
        lock.lock()
        defer { lock.unlock() }
        return bass
    }

    func reset() {
        lock.lock()
        for index in bands.indices { bands[index] = 0 }
        bass = 0
        lock.unlock()
    }

    // MARK: Radix-2 FFT (in-place, fixed size)

    private func fft() {
        let n = fftSize
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 {
                j ^= bit
                bit >>= 1
            }
            j |= bit
            if i < j {
                real.swapAt(i, j)
                imaginary.swapAt(i, j)
            }
        }

        var length = 2
        while length <= n {
            let angle = -2 * Float.pi / Float(length)
            let wReal = cos(angle)
            let wImaginary = sin(angle)
            var start = 0
            while start < n {
                var curReal: Float = 1
                var curImaginary: Float = 0
                let half = length / 2
                for k in 0..<half {
                    let aReal = real[start + k]
                    let aImaginary = imaginary[start + k]
                    let bReal = real[start + k + half]
                    let bImaginary = imaginary[start + k + half]

                    let vReal = bReal * curReal - bImaginary * curImaginary
                    let vImaginary = bReal * curImaginary + bImaginary * curReal

                    real[start + k] = aReal + vReal
                    imaginary[start + k] = aImaginary + vImaginary
                    real[start + k + half] = aReal - vReal
                    imaginary[start + k + half] = aImaginary - vImaginary

                    let nextReal = curReal * wReal - curImaginary * wImaginary
                    curImaginary = curReal * wImaginary + curImaginary * wReal
                    curReal = nextReal
                }
                start += length
            }
            length <<= 1
        }
    }
}

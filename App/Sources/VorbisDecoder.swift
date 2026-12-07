import AVFoundation

/// Swift face of the stb_vorbis bridge. Decodes Ogg Vorbis / Ogg (uncompressed
/// vorbis only — Opus files are rejected by stb and surface as unsupported).
final class VorbisDecoder {
    private var handle: OpaquePointer?
    private var scratch: [Float] = []

    let channels: Int
    let sampleRate: Double
    let totalFrames: Int64

    var duration: Double {
        sampleRate > 0 ? Double(totalFrames) / sampleRate : 0
    }

    init?(url: URL) {
        var channelCount: Int32 = 0
        var rate: Int32 = 0
        var frames: Int64 = 0
        var error: Int32 = 0

        let opened = url.path.withCString { path -> OpaquePointer? in
            mt_vorbis_open(path, &channelCount, &rate, &frames, &error)
        }

        guard let opened, channelCount > 0, rate > 0 else { return nil }

        handle = opened
        channels = Int(channelCount)
        sampleRate = Double(rate)
        totalFrames = frames
    }

    deinit {
        close()
    }

    func close() {
        guard let handle else { return }
        mt_vorbis_close(handle)
        self.handle = nil
    }

    /// Decodes the next chunk into a deinterleaved float buffer ready for
    /// AVAudioPlayerNode. Returns nil at end of stream or on error.
    func readBuffer(frames requested: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard let handle, requested > 0 else { return nil }
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: AVAudioChannelCount(channels)
        ) else { return nil }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: requested) else { return nil }

        let capacity = Int(requested) * channels
        if scratch.count < capacity {
            scratch = [Float](repeating: 0, count: capacity)
        }

        let decoded: Int32 = scratch.withUnsafeMutableBufferPointer { pointer in
            guard let base = pointer.baseAddress else { return 0 }
            return Int32(mt_vorbis_read(handle, base, Int32(requested)))
        }

        guard decoded > 0 else { return nil }
        buffer.frameLength = AVAudioFrameCount(decoded)

        guard let destination = buffer.floatChannelData else { return nil }
        let frameCount = Int(decoded)
        for channel in 0..<channels {
            let offset = channel
            for frame in 0..<frameCount {
                destination[channel][frame] = scratch[frame * channels + offset]
            }
        }
        return buffer
    }

    func seek(toFrame frame: Int64) -> Bool {
        guard let handle else { return false }
        let clamped = max(0, min(frame, max(0, totalFrames - 1)))
        return mt_vorbis_seek(handle, clamped) == 1
    }
}

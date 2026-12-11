import AVFoundation
import Foundation

@main
enum AudioLevelMeterTests {
    static func main() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
        buffer.frameLength = 4
        let channels = buffer.floatChannelData!
        for channel in 0..<2 {
            for frame in 0..<4 { channels[channel][frame] = 0 }
        }
        channels[1][2] = -0.5
        let meter = AudioLevelMeter()
        meter.process(buffer)
        let first = meter.read()
        precondition(abs(first.decibels - (-6.0206)) < 0.01 && !first.clipped)
        channels[0][1] = 1
        meter.process(buffer)
        precondition(meter.read().clipped)
        precondition(meter.read().clipped)
        meter.resetClip()
        precondition(!meter.read().clipped)
        print("AudioLevelMeter tests passed")
    }
}

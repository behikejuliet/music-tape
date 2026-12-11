import Foundation

@main
enum TransitionTests {
    static func main() throws {
        var settings = TransitionSettings()
        precondition(settings.mode == .off && settings.overlap(outgoing: 60, incoming: 90) == 0)
        settings.mode = .gapless
        precondition(settings.overlap(outgoing: 60, incoming: 90) == 0)
        settings.mode = .crossfade
        settings.seconds = 99
        precondition(settings.boundedSeconds == 12)
        precondition(settings.overlap(outgoing: 60, incoming: 90) == 12)
        precondition(settings.overlap(outgoing: 2, incoming: 90) == 1)
        precondition(settings.overlap(outgoing: 60, incoming: 0.2) == 0.1)
        settings.seconds = -2
        precondition(settings.boundedSeconds == 1)
        settings.seconds = .nan
        precondition(settings.boundedSeconds == 5)
        precondition(settings.overlap(outgoing: .infinity, incoming: 30) == 0)
        for step in -10...110 {
            let gains = TransitionSettings.gains(progress: Double(step) / 100)
            precondition(gains.outgoing >= 0 && gains.incoming >= 0)
            precondition(abs(gains.outgoing + gains.incoming - 1) < 0.000001)
        }
        settings.seconds = 8
        let restored = try JSONDecoder().decode(TransitionSettings.self, from: JSONEncoder().encode(settings))
        precondition(restored == settings)
        print("Transition mode, overlap bounds, short tracks, gain and persistence tests passed")
    }
}

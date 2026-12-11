import Foundation

@main
enum EQSettingsTests {
    static func main() throws {
        var settings = EQSettings()
        precondition(settings.loudness == 0 && !settings.bypassEffects)
        settings.loudness = 120
        precondition(settings.loudness == 100)
        settings.loudness = -1
        precondition(settings.loudness == 0)
        settings.loudness = 40
        settings.bypassEffects = true
        let roundTrip = try JSONDecoder().decode(EQSettings.self, from: JSONEncoder().encode(settings))
        precondition(roundTrip.loudness == 40 && roundTrip.bypassEffects)

        let data = try JSONEncoder().encode(settings)
        guard var old = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            preconditionFailure("Expected JSON object")
        }
        old.removeValue(forKey: "storedLoudness")
        old.removeValue(forKey: "storedBypass")
        let legacy = try JSONDecoder().decode(EQSettings.self, from: JSONSerialization.data(withJSONObject: old))
        precondition(legacy.loudness == 0 && !legacy.bypassEffects)
        print("EQSettings tests passed")
    }
}

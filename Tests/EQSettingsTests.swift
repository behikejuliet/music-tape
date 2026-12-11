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
        settings.bypassEffects = false
        settings.gains[1] = 8
        settings.bassBoost = 4
        settings.preamp = -2
        let profile = DSPProfile(settings: settings, volume: 0.2)
        precondition(profile.preamp <= -14 && profile.gains[1] > 8)
        precondition(DSPProfile(settings: settings, volume: 1).gains[1] == 8)
        settings.bypassEffects = true
        let bypass = DSPProfile(settings: settings, volume: 0)
        precondition(bypass.gains.allSatisfy { $0 == 0 } && bypass.preamp == 0 && bypass.reverb == 0 && bypass.delay == 0)

        let suite = "musictape.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EQStore(defaults: defaults)
        store.settings = settings
        store.savePreset(name: "  Test  ")
        store.savePreset(name: "  ")
        precondition(store.savedPresets.count == 1 && store.savedPresets[0].name == "Test")
        store.duplicatePreset(store.savedPresets[0])
        precondition(Set(store.savedPresets.map(\.id)).count == 2)
        let reloaded = EQStore(defaults: defaults)
        precondition(reloaded.settings == settings && reloaded.savedPresets.count == 2)
        precondition(reloaded.savedPresets.allSatisfy { $0.settings == settings })
        reloaded.deletePreset(reloaded.savedPresets[0])
        precondition(EQStore(defaults: defaults).savedPresets.count == 1)
        print("EQSettings tests passed")
    }
}

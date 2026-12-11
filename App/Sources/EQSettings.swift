import Foundation
import Combine

// MARK: - Reverb rooms

enum ReverbRoom: String, Codable, CaseIterable, Identifiable {
    case smallRoom, mediumHall, cathedral, plate

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smallRoom: return "Small Room"
        case .mediumHall: return "Medium Hall"
        case .cathedral: return "Cathedral"
        case .plate: return "Plate"
        }
    }

    var subtitle: String {
        switch self {
        case .smallRoom: return "Ruang kecil, pantulan rapat"
        case .mediumHall: return "Aula konser, ekor sedang"
        case .cathedral: return "Gema panjang, sangat luas"
        case .plate: return "Piringan metalik, vokal tebal"
        }
    }
}

// MARK: - Presets

enum EQPreset: String, Codable, CaseIterable, Identifiable {
    case flat, bassBooster, vocal, rock, jazz, acoustic, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .flat: return "Flat"
        case .bassBooster: return "Bass Booster"
        case .vocal: return "Vocal"
        case .rock: return "Rock"
        case .jazz: return "Jazz"
        case .acoustic: return "Acoustic"
        case .custom: return "Custom"
        }
    }

    var gains: [Double] {
        switch self {
        case .flat:
            return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        case .bassBooster:
            return [7.5, 6.0, 4.0, 2.5, 0.5, 0, -0.5, 0, 1.0, 1.5]
        case .vocal:
            return [-3.0, -2.0, -1.0, 1.0, 3.0, 4.5, 4.0, 2.5, 0.5, -1.0]
        case .rock:
            return [5.0, 4.0, 2.5, 0.5, -1.0, -0.5, 1.5, 3.0, 4.0, 3.5]
        case .jazz:
            return [3.0, 2.0, 1.0, 1.5, -1.0, -1.5, 0, 1.5, 2.5, 2.0]
        case .acoustic:
            return [2.0, 1.5, 1.0, 1.5, 2.0, 2.5, 2.0, 1.5, 1.0, 0.5]
        case .custom:
            return []
        }
    }
}

// MARK: - Settings

struct EQSettings: Codable, Equatable {
    var isEnabled: Bool = true
    var gains: [Double] = Array(repeating: 0, count: 10)
    var preset: EQPreset = .flat
    var bassBoost: Double = 0        // 0…12 dB, low shelf at 80 Hz
    var preamp: Double = 0           // -12…0 dB, fed to the limiter
    var reverbMix: Double = 0        // 0…100 %
    var reverbRoom: ReverbRoom = .mediumHall
    var delayMix: Double = 0         // 0…30 %
    // Optional storage keeps older v1.1 settings and saved presets decodable.
    private var storedLoudness: Double? = nil
    private var storedBypass: Bool? = nil

    var loudness: Double {
        get { min(100, max(0, storedLoudness ?? 0)) }
        set { storedLoudness = min(100, max(0, newValue)) }
    }

    var bypassEffects: Bool {
        get { storedBypass ?? false }
        set { storedBypass = newValue }
    }

    static let frequencies: [Double] = [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    static func label(for frequency: Double) -> String {
        frequency >= 1_000 ? "\(Int(frequency / 1_000))k" : "\(Int(frequency))"
    }

    mutating func apply(_ preset: EQPreset) {
        self.preset = preset
        if preset != .custom { gains = preset.gains }
    }

    mutating func setGain(_ value: Double, at index: Int) {
        guard gains.indices.contains(index) else { return }
        gains[index] = max(-12, min(12, value))
        preset = .custom
    }

    mutating func reset() {
        self = EQSettings()
    }

    /// -12 dB at full bass boost, so the low shelf never clips the chain.
    var limiterPreGain: Double {
        -(bassBoost * 0.55) + preamp
    }
}

// MARK: - Store

struct SavedEQPreset: Codable, Identifiable {
    var id: UUID
    var name: String
    var settings: EQSettings
}

final class EQStore: ObservableObject {
    @Published var settings: EQSettings {
        didSet { persist() }
    }
    @Published private(set) var savedPresets: [SavedEQPreset] = []

    private let key = "musictape.eq.v1"
    private let presetsKey = "musictape.eq.presets.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(EQSettings.self, from: data),
           decoded.gains.count == EQSettings.frequencies.count {
            settings = decoded
        } else {
            settings = EQSettings()
        }
        if let data = UserDefaults.standard.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([SavedEQPreset].self, from: data) {
            savedPresets = decoded.filter { $0.settings.gains.count == EQSettings.frequencies.count }
        }
    }

    func savePreset(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        savedPresets.append(SavedEQPreset(id: UUID(), name: name, settings: settings))
        persistPresets()
    }

    func duplicatePreset(_ preset: SavedEQPreset) {
        savedPresets.append(SavedEQPreset(id: UUID(), name: preset.name + " salinan", settings: preset.settings))
        persistPresets()
    }

    func deletePreset(_ preset: SavedEQPreset) {
        savedPresets.removeAll { $0.id == preset.id }
        persistPresets()
    }

    private func persistPresets() {
        guard let data = try? JSONEncoder().encode(savedPresets) else { return }
        UserDefaults.standard.set(data, forKey: presetsKey)
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

import Foundation

// MARK: - Audio quality

enum AudioQuality: String, Codable {
    case lossless
    case hiRes
    case lossy

    var label: String? {
        switch self {
        case .lossless: return "Lossless"
        case .hiRes: return "Hi-Res Lossless"
        case .lossy: return nil
        }
    }

    var badge: String {
        switch self {
        case .lossless: return "ALAC"
        case .hiRes: return "HI-RES"
        case .lossy: return "AAC"
        }
    }
}

// MARK: - Track

struct Track: Identifiable, Codable, Hashable {
    let id: UUID
    var sourceID: UUID
    /// Path relative to the imported folder (or the file name for single-file imports).
    var relativePath: String
    var fileName: String
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var genre: String?
    var trackNumber: Int?
    var discNumber: Int?
    var duration: Double
    var sampleRate: Double
    var bitDepth: Int?
    var channelCount: Int
    var isLossless: Bool
    var container: String
    var addedAt: Date
    /// Four hex colours sampled from the cover, used by the fluid background.
    var palette: [UInt32]
    var artworkKey: String?
    var favorite: Bool

    var quality: AudioQuality {
        guard isLossless else { return .lossy }
        if sampleRate > 48_000 || (bitDepth ?? 16) > 16 { return .hiRes }
        return .lossless
    }

    var qualityLabel: String? { quality.label }

    var subtitle: String {
        if artist.isEmpty { return album }
        if album.isEmpty { return artist }
        return "\(artist) — \(album)"
    }

    var durationLabel: String { Self.timeLabel(duration) }

    var resolutionLabel: String {
        let khz = sampleRate / 1000.0
        let rate = khz.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", khz)
            : String(format: "%.1f", khz)
        if let depth = bitDepth, isLossless {
            return "\(depth)-bit / \(rate) kHz"
        }
        return "\(rate) kHz"
    }

    static func timeLabel(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Library source

/// Imported sources. Managed imports are copied into Documents/Music; older
/// external sources retain bookmarks. Tracks store source-relative paths.
struct LibrarySource: Identifiable, Codable, Hashable {
    var id: UUID
    var bookmark: Data
    var displayName: String
    var isFolder: Bool
    var addedAt: Date
}

// MARK: - Groupings

struct AlbumGroup: Identifiable, Hashable {
    var id: String { "\(albumArtist)|\(album)" }
    var album: String
    var albumArtist: String
    var tracks: [Track]

    var first: Track? { tracks.first }
    var duration: Double { tracks.reduce(0) { $0 + $1.duration } }
    var artworkKey: String? { tracks.first(where: { $0.artworkKey != nil })?.artworkKey }
    var count: Int { tracks.count }
}

struct ArtistGroup: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var tracks: [Track]

    var albumCount: Int { Set(tracks.map(\.album)).count }
    var artworkKey: String? { tracks.first(where: { $0.artworkKey != nil })?.artworkKey }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var trackIDs: [UUID]
    var createdAt: Date
}

// MARK: - Queue

enum RepeatMode: String, Codable {
    case off, all, one

    mutating func advance() {
        switch self {
        case .off: self = .all
        case .all: self = .one
        case .one: self = .off
        }
    }

    var symbol: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

// MARK: - App info

enum AppInfo {
    /// Mirrors CFBundleShortVersionString in Info.plist. One place to bump.
    static let version = "1.2.0"
}

// MARK: - Palette
enum PaletteBuilder {
    static let fallback: [UInt32] = [0x2B1A2E, 0x3E1B2C, 0x1B1B2E, 0x0C0C12]

    /// Mixes a colour toward the background so text stays legible over it.
    static func dim(_ hex: UInt32, by amount: Double) -> UInt32 {
        let r = Double((hex >> 16) & 0xFF)
        let g = Double((hex >> 8) & 0xFF)
        let b = Double(hex & 0xFF)
        let k = max(0, min(1, 1 - amount))
        return (UInt32(r * k) << 16) | (UInt32(g * k) << 8) | UInt32(b * k)
    }
}

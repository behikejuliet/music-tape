import SwiftUI
import UIKit
import ImageIO
import AVFoundation

// MARK: - Stable hashing

enum StableHash {
    /// FNV-1a — stable across launches, unlike `hashValue`.
    static func hex(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}

// MARK: - Artwork cache

/// Artwork lives on disk as the original embedded bytes; nothing is re-encoded,
/// so a 3000 px cover stays a 3000 px cover.
final class ArtworkStore {
    static let shared = ArtworkStore()

    private let directory: URL
    private let memory = NSCache<NSString, UIImage>()
    private let io = DispatchQueue(label: "dev.zakif.musictape.artwork", qos: .utility)

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        directory = caches.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.countLimit = 120
    }

    func key(albumArtist: String, album: String) -> String {
        StableHash.hex("\(albumArtist.lowercased())|\(album.lowercased())")
    }

    @discardableResult
    func store(_ data: Data, key: String) -> String? {
        guard data.count > 100 else { return nil }
        let url = directory.appendingPathComponent(key)
        do {
            try data.write(to: url, options: .atomic)
            if let image = UIImage(data: data) {
                memory.setObject(image, forKey: key as NSString)
            }
            return key
        } catch {
            return nil
        }
    }

    func image(for key: String?) -> UIImage? {
        guard let key, !key.isEmpty else { return nil }
        if let cached = memory.object(forKey: key as NSString) { return cached }
        let url = directory.appendingPathComponent(key)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    func data(for key: String?) -> Data? {
        guard let key, !key.isEmpty else { return nil }
        return try? Data(contentsOf: directory.appendingPathComponent(key))
    }

    func purge() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
}

// MARK: - Palette extraction

enum ArtworkPalette {
    /// Downsamples to 32 px, buckets to 4 bits per channel and keeps four
    /// well-separated, reasonably saturated colours. Runs off the main thread.
    static func extract(_ data: Data) -> [UInt32] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return PaletteBuilder.fallback
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 32
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return PaletteBuilder.fallback
        }

        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return PaletteBuilder.fallback }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        struct Bucket {
            var r = 0.0, g = 0.0, b = 0.0
            var count = 0
        }
        var buckets: [Int: Bucket] = [:]

        for index in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[index]) / 255.0
            let g = Double(pixels[index + 1]) / 255.0
            let b = Double(pixels[index + 2]) / 255.0
            let a = Double(pixels[index + 3]) / 255.0
            if a < 0.6 { continue }

            let maxC = max(r, g, b), minC = min(r, g, b)
            let value = maxC, saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
            // Reject near-white and near-black noise; keep coloured midtones.
            if value < 0.10 || (value > 0.94 && saturation < 0.10) { continue }

            let key = (Int(r * 15) << 8) | (Int(g * 15) << 4) | Int(b * 15)
            var bucket = buckets[key] ?? Bucket()
            bucket.r += r; bucket.g += g; bucket.b += b; bucket.count += 1
            buckets[key] = bucket
        }

        let scored = buckets.values.compactMap { bucket -> (color: (Double, Double, Double), score: Double)? in
            guard bucket.count > 0 else { return nil }
            let n = Double(bucket.count)
            let r = bucket.r / n, g = bucket.g / n, b = bucket.b / n
            let maxC = max(r, g, b), minC = min(r, g, b)
            let value = maxC
            let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
            // Favour big areas, then saturation; dark colours get lifted later.
            let score = sqrt(n) * (0.35 + saturation) * (0.55 + value)
            return ((r, g, b), score)
        }.sorted { $0.score > $1.score }

        var picked: [(Double, Double, Double)] = []
        for candidate in scored {
            let distance = picked.map { existing in
                pow(existing.0 - candidate.color.0, 2)
                    + pow(existing.1 - candidate.color.1, 2)
                    + pow(existing.2 - candidate.color.2, 2)
            }.min() ?? 1
            if distance < 0.06 { continue }
            picked.append(candidate.color)
            if picked.count == 4 { break }
        }

        if picked.isEmpty { return PaletteBuilder.fallback }

        let hexes = picked.map { color -> UInt32 in
            // Lift so the mesh reads on a black screen and text keeps contrast.
            let r = min(1, color.0 * 0.82 + 0.10)
            let g = min(1, color.1 * 0.82 + 0.10)
            let b = min(1, color.2 * 0.82 + 0.10)
            return (UInt32(r * 255) << 16) | (UInt32(g * 255) << 8) | UInt32(b * 255)
        }

        var result = hexes
        while result.count < 4 { result.append(PaletteBuilder.fallback[result.count % 4]) }
        return result
    }
}

// MARK: - Security scoped access

/// Keeps a security-scoped URL open for exactly as long as the owner lives.
final class ScopedAccess {
    let url: URL
    private let didStart: Bool

    init?(_ url: URL) {
        self.url = url
        self.didStart = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStart { url.stopAccessingSecurityScopedResource() }
    }
}

// MARK: - Import engine

/// Pure, off-main scanner. It never copies audio: it reads tags and artwork and
/// returns records that point back at the user's original file.
enum ImportEngine {
    static let audioExtensions: Set<String> = [
        "flac", "alac", "wav", "wave", "aif", "aiff", "aifc",
        "mp3", "m4a", "mp4", "aac", "caf", "ogg", "oga", "opus"
    ]

    struct Result {
        var tracks: [Track]
        var warnings: [String]
    }

    static func scan(
        url: URL,
        sourceID: UUID,
        isFolder: Bool,
        existingRelativePaths: Set<String>
    ) -> Result {
        var files: [(url: URL, relative: String)] = []

        if isFolder {
            let keys: [URLResourceKey] = [.isRegularFileKey, .nameKey, .isHiddenKey]
            guard let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                return Result(tracks: [], warnings: ["Folder tidak bisa dibaca."])
            }
            let basePath = url.standardizedFileURL.path
            for case let fileURL as URL in enumerator {
                guard audioExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
                let values = try? fileURL.resourceValues(forKeys: Set(keys))
                if values?.isRegularFile != true { continue }
                let full = fileURL.standardizedFileURL.path
                let relative = full.hasPrefix(basePath)
                    ? String(full.dropFirst(basePath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    : fileURL.lastPathComponent
                files.append((fileURL, relative))
            }
        } else {
            for file in filesAt(url) where audioExtensions.contains(file.pathExtension.lowercased()) {
                files.append((file, file.lastPathComponent))
            }
        }

        files.sort { $0.relative.localizedStandardCompare($1.relative) == .orderedAscending }

        var tracks: [Track] = []
        var warnings: [String] = []

        for entry in files {
            if existingRelativePaths.contains(entry.relative) { continue }
            if let track = makeTrack(url: entry.url, relative: entry.relative, sourceID: sourceID) {
                tracks.append(track)
            } else {
                warnings.append("Gagal membaca \(entry.url.lastPathComponent)")
            }
        }

        return Result(tracks: tracks, warnings: warnings)
    }

    private static func filesAt(_ url: URL) -> [URL] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return [] }
        if isDirectory.boolValue {
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            return contents.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        }
        return [url]
    }

    /// Flat list of supported audio files plus the path each one keeps inside the
    /// managed Music directory.
    static func audioFiles(in url: URL, isFolder: Bool) -> [(url: URL, relative: String)] {
        if !isFolder {
            guard audioExtensions.contains(url.pathExtension.lowercased()) else { return [] }
            return [(url, url.lastPathComponent)]
        }

        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        let base = url.standardizedFileURL.path
        var found: [(url: URL, relative: String)] = []
        for case let fileURL as URL in enumerator {
            guard audioExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let full = fileURL.standardizedFileURL.path
            let relative = full.hasPrefix(base)
                ? String(full.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                : fileURL.lastPathComponent
            found.append((fileURL, relative))
        }
        return found.sorted { $0.relative.localizedStandardCompare($1.relative) == .orderedAscending }
    }

    /// Copies a picked file into the app container. Returns the copy plus its path
    /// relative to `directory`, or nil when the copy fails.
    static func adopt(_ source: URL, into directory: URL, relative: String) -> (url: URL, relative: String)? {
        let trimmed = relative.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let leaf = trimmed.isEmpty ? source.lastPathComponent : trimmed
        var target = directory.appendingPathComponent(leaf)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        if source.standardizedFileURL.path == target.standardizedFileURL.path {
            return (target, leaf)
        }

        if FileManager.default.fileExists(atPath: target.path) {
            let folder = target.deletingLastPathComponent()
            let stem = target.deletingPathExtension().lastPathComponent
            let ext = target.pathExtension
            var counter = 2
            repeat {
                let name = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
                target = folder.appendingPathComponent(name)
                counter += 1
            } while FileManager.default.fileExists(atPath: target.path) && counter < 1_000
        }

        do {
            try FileManager.default.copyItem(at: source, to: target)
        } catch {
            return nil
        }

        let relativePath = target.path.hasPrefix(directory.path)
            ? String(target.path.dropFirst(directory.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            : leaf
        return (target, relativePath)
    }

    /// Public entry point for the import pipeline (`makeTrack` stays private).
    static func track(url: URL, relative: String, sourceID: UUID) -> Track? {
        makeTrack(url: url, relative: relative, sourceID: sourceID)
    }

    private static func makeTrack(url: URL, relative: String, sourceID: UUID) -> Track? {
        let scoped = ScopedAccess(url)
        defer { _ = scoped }

        let parsed = AudioMetadataReader.read(url: url)
        var tags = parsed.tags
        let container = parsed.container

        var sampleRate = tags.sampleRate ?? 44_100
        var channels = tags.channelCount ?? 2
        var duration = tags.duration ?? 0
        var lossless = tags.isLossless

        // Container parsers are the authority for tags; AVAudioFile is the
        // authority for the decoded stream, so it wins for rate/duration.
        if let file = try? AVAudioFile(forReading: url) {
            let format = file.fileFormat
            sampleRate = format.sampleRate
            channels = Int(format.channelCount)
            if file.length > 0, format.sampleRate > 0 {
                duration = Double(file.length) / format.sampleRate
            }
            if format.commonFormat == .pcmFormatFloat32 || format.commonFormat == .pcmFormatInt16
                || format.commonFormat == .pcmFormatInt32 {
                if tags.bitDepth == nil, format.streamDescription.pointee.mBitsPerChannel > 0 {
                    tags.bitDepth = Int(format.streamDescription.pointee.mBitsPerChannel)
                }
            }
            switch container {
            case .flac, .wav, .aiff, .caf: lossless = true
            case .m4a: lossless = lossless || tags.isLossless
            default: break
            }
        }

        if duration <= 0 {
            duration = 0
        }

        let albumArtist = tags.albumArtist?.isEmpty == false ? tags.albumArtist! : (tags.artist ?? "Artis Tidak Dikenal")
        let album = tags.album?.isEmpty == false ? tags.album! : "Album Tidak Dikenal"
        let title = tags.title?.isEmpty == false ? tags.title! : url.deletingPathExtension().lastPathComponent
        let artist = tags.artist?.isEmpty == false ? tags.artist! : albumArtist

        var artworkKey: String?
        var palette = PaletteBuilder.fallback
        if let artwork = tags.artwork, artwork.count > 100 {
            let key = ArtworkStore.shared.key(albumArtist: albumArtist, album: album)
            artworkKey = ArtworkStore.shared.store(artwork, key: key)
            palette = ArtworkPalette.extract(artwork)
        }

        return Track(
            id: UUID(),
            sourceID: sourceID,
            relativePath: relative,
            fileName: url.lastPathComponent,
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            genre: tags.genre,
            trackNumber: tags.trackNumber,
            discNumber: tags.discNumber,
            duration: duration,
            sampleRate: sampleRate,
            bitDepth: tags.bitDepth,
            channelCount: channels,
            isLossless: lossless,
            container: container.rawValue,
            addedAt: Date(),
            palette: palette,
            artworkKey: artworkKey,
            favorite: false
        )
    }
}

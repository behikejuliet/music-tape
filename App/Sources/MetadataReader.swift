//
//  MetadataReader.swift
//  MusicTape
//
//  Embedded audio metadata parsing built on Foundation's FileHandle.
//  No AVFoundation, no UIKit, no third-party code.
//

import Foundation

// MARK: - Public model

struct AudioTags: Equatable {
    var title: String? = nil
    var artist: String? = nil
    var album: String? = nil
    var albumArtist: String? = nil
    var genre: String? = nil
    var trackNumber: Int? = nil
    var trackTotal: Int? = nil
    var discNumber: Int? = nil
    var year: Int? = nil
    var duration: Double? = nil
    var sampleRate: Double? = nil
    var bitDepth: Int? = nil
    var channelCount: Int? = nil
    var isLossless: Bool = false
    var artwork: Data? = nil
    var artworkMimeType: String? = nil
}

enum AudioContainer: String {
    case flac
    case mp3
    case m4a
    case wav
    case aiff
    case ogg
    case opus
    case caf
    case other
}

enum AudioMetadataReader {

    /// Sniffs the container from the first bytes and file extension, then parses tags.
    /// This never throws: on any failure it returns whatever was decoded before the failure.
    static func read(url: URL) -> (tags: AudioTags, container: AudioContainer) {
        let container = container(of: url)
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return (AudioTags(), container)
        }
        defer { try? handle.close() }

        let size = fileSize(handle)
        var tags: AudioTags
        switch container {
        case .flac:
            tags = FLACParser.parse(handle: handle, fileSize: size)
        case .mp3:
            tags = MP3Parser.parse(handle: handle, fileSize: size)
        case .m4a:
            tags = MP4Parser.parse(handle: handle, fileSize: size)
        case .wav:
            tags = WAVParser.parse(handle: handle, fileSize: size)
        case .aiff:
            tags = AIFFParser.parse(handle: handle, fileSize: size)
        case .caf:
            tags = CAFParser.parse(handle: handle, fileSize: size)
        case .ogg, .opus:
            tags = OggParser.parse(handle: handle, fileSize: size)
        case .other:
            tags = AudioTags()
        }
        return (sanitized(tags), container)
    }

    /// Cheap container sniff. Reads at most 64 KiB; the extension only breaks ties.
    static func container(of url: URL) -> AudioContainer {
        let ext = url.pathExtension.lowercased()
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return containerForExtension(ext)
        }
        defer { try? handle.close() }
        guard let head = readFile(handle, at: 0, count: sniffBytes), !head.isEmpty else {
            return containerForExtension(ext)
        }

        if matches(head, at: 0, "fLaC") { return .flac }

        if matches(head, at: 0, "OggS") {
            if containsBytes(head, "OpusHead") { return .opus }
            if containsBytes(head, "vorbis") { return .ogg }
            if containsBytes(head, "FLAC") { return .ogg }
            return ext == "opus" ? .opus : .ogg
        }

        if matches(head, at: 0, "RIFF"), matches(head, at: 8, "WAVE") { return .wav }
        if matches(head, at: 0, "FORM"),
           matches(head, at: 8, "AIFF") || matches(head, at: 8, "AIFC") {
            return .aiff
        }
        if matches(head, at: 0, "caff") { return .caf }

        if matches(head, at: 0, "ID3") {
            // Some FLAC/WAV/AIFF files carry a leading ID3v2 tag. The extension
            // is the only cheap way to tell those apart from a bare MP3.
            switch ext {
            case "flac": return .flac
            case "aiff", "aif", "aifc": return .aiff
            case "wav", "wave": return .wav
            default: return .mp3
            }
        }

        if head.count >= 8 {
            let brand = fourCC(head, 4)
            if brand == "ftyp" || brand == "moov" || brand == "mdat"
                || brand == "free" || brand == "wide" {
                return .m4a
            }
        }

        if head.count >= 2, head[0] == 0xFF, (head[1] & 0xE0) == 0xE0 { return .mp3 }

        return containerForExtension(ext)
    }
}

// MARK: - Limits and small constants

private let sniffBytes = 64 * 1024
private let maxArtworkBytes = 12 * 1024 * 1024
private let maxMetadataBytes = 16 * 1024 * 1024
private let minArtworkBytes = 100
private let maxOggHeaderBytes = 24 * 1024 * 1024

private func containerForExtension(_ ext: String) -> AudioContainer {
    switch ext {
    case "flac": return .flac
    case "mp3", "mp2", "mpga": return .mp3
    case "m4a", "m4b", "m4p", "mp4", "alac": return .m4a
    case "wav", "wave", "bwf": return .wav
    case "aif", "aiff", "aifc": return .aiff
    case "ogg", "oga": return .ogg
    case "opus": return .opus
    case "caf": return .caf
    default: return .other
    }
}

// MARK: - ByteReader

private struct ByteReader {
    let bytes: [UInt8]
    private(set) var offset: Int = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var remaining: Int { bytes.count > offset ? bytes.count - offset : 0 }
    var isAtEnd: Bool { offset >= bytes.count }

    mutating func seek(to newOffset: Int) -> Bool {
        guard newOffset >= 0, newOffset <= bytes.count else { return false }
        offset = newOffset
        return true
    }

    mutating func skip(_ count: Int) -> Bool {
        guard count >= 0, count <= remaining else { return false }
        offset += count
        return true
    }

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        let value = bytes[offset]
        offset += 1
        return value
    }

    mutating func u16be() -> UInt16? {
        guard offset + 2 <= bytes.count else { return nil }
        let value = UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
        offset += 2
        return value
    }

    mutating func u24be() -> UInt32? {
        guard offset + 3 <= bytes.count else { return nil }
        let value = UInt32(bytes[offset]) << 16
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2])
        offset += 3
        return value
    }

    mutating func u32be() -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[offset]) << 24
            | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
        offset += 4
        return value
    }

    mutating func u64be() -> UInt64? {
        guard offset + 8 <= bytes.count else { return nil }
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(bytes[offset + index])
        }
        offset += 8
        return value
    }

    mutating func u16le() -> UInt16? {
        guard offset + 2 <= bytes.count else { return nil }
        let value = UInt16(bytes[offset + 1]) << 8 | UInt16(bytes[offset])
        offset += 2
        return value
    }

    mutating func u32le() -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[offset + 3]) << 24
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset])
        offset += 4
        return value
    }

    mutating func u64le() -> UInt64? {
        guard offset + 8 <= bytes.count else { return nil }
        var value: UInt64 = 0
        for index in (0..<8).reversed() {
            value = (value << 8) | UInt64(bytes[offset + index])
        }
        offset += 8
        return value
    }

    mutating func f64be() -> Double? {
        guard let bits = u64be() else { return nil }
        return Double(bitPattern: bits)
    }

    // Decodes a 4-byte synchsafe integer (7 significant bits per byte).
    mutating func syncSafe() -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        var value: UInt32 = 0
        for index in 0..<4 {
            value = (value << 7) | UInt32(bytes[offset + index] & 0x7F)
        }
        offset += 4
        return value
    }

    mutating func bytes(_ count: Int) -> [UInt8]? {
        guard count >= 0, count <= remaining else { return nil }
        let start = offset
        offset += count
        return Array(bytes[start..<offset])
    }

    // ASCII/Latin-1 string; Latin-1 keeps four-character MP4 atoms such as
    // the copyright sign intact.
    mutating func string(ascii count: Int) -> String? {
        guard let raw = bytes(count) else { return nil }
        return latin1String(raw)
    }
}

// MARK: - File plumbing

private func readFile(_ handle: FileHandle, at offset: UInt64, count: Int) -> [UInt8]? {
    guard count > 0, count <= maxMetadataBytes else { return nil }
    guard (try? handle.seek(toOffset: offset)) != nil else { return nil }
    guard let data = try? handle.read(upToCount: count), !data.isEmpty else { return nil }
    return [UInt8](data)
}

private func fileSize(_ handle: FileHandle) -> UInt64 {
    guard let end = try? handle.seekToEnd() else { return 0 }
    return end
}

private func fixedU16BE(_ bytes: [UInt8], _ index: Int) -> UInt16? {
    guard index >= 0, index + 2 <= bytes.count else { return nil }
    return UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
}

private func fixedU32BE(_ bytes: [UInt8], _ index: Int) -> UInt32? {
    guard index >= 0, index + 4 <= bytes.count else { return nil }
    return UInt32(bytes[index]) << 24
        | UInt32(bytes[index + 1]) << 16
        | UInt32(bytes[index + 2]) << 8
        | UInt32(bytes[index + 3])
}

private func fixedU64BE(_ bytes: [UInt8], _ index: Int) -> UInt64? {
    guard index >= 0, index + 8 <= bytes.count else { return nil }
    var value: UInt64 = 0
    for step in 0..<8 {
        value = (value << 8) | UInt64(bytes[index + step])
    }
    return value
}

private func fixedU16LE(_ bytes: [UInt8], _ index: Int) -> UInt16? {
    guard index >= 0, index + 2 <= bytes.count else { return nil }
    return UInt16(bytes[index + 1]) << 8 | UInt16(bytes[index])
}

private func fixedU32LE(_ bytes: [UInt8], _ index: Int) -> UInt32? {
    guard index >= 0, index + 4 <= bytes.count else { return nil }
    return UInt32(bytes[index + 3]) << 24
        | UInt32(bytes[index + 2]) << 16
        | UInt32(bytes[index + 1]) << 8
        | UInt32(bytes[index])
}

private func fixedI64BE(_ bytes: [UInt8], _ index: Int) -> Int64? {
    guard let raw = fixedU64BE(bytes, index) else { return nil }
    return Int64(bitPattern: raw)
}

private func syncSafeValue(_ bytes: [UInt8], _ index: Int) -> UInt32? {
    guard index >= 0, index + 4 <= bytes.count else { return nil }
    var value: UInt32 = 0
    for step in 0..<4 {
        value = (value << 7) | UInt32(bytes[index + step] & 0x7F)
    }
    return value
}

private func matches(_ bytes: [UInt8], at offset: Int, _ text: String) -> Bool {
    let needle = Array(text.utf8)
    guard offset >= 0, offset + needle.count <= bytes.count else { return false }
    for index in 0..<needle.count {
        if bytes[offset + index] != needle[index] { return false }
    }
    return true
}

private func containsBytes(_ haystack: [UInt8], _ text: String) -> Bool {
    let needle = Array(text.utf8)
    guard !needle.isEmpty, haystack.count >= needle.count else { return false }
    var index = 0
    let limit = haystack.count - needle.count
    while index <= limit {
        if haystack[index..<(index + needle.count)].elementsEqual(needle) { return true }
        index += 1
    }
    return false
}

private func fourCC(_ bytes: [UInt8], _ offset: Int) -> String {
    guard offset >= 0, offset + 4 <= bytes.count else { return "" }
    return latin1String(bytes[offset..<(offset + 4)])
}

// Maps bytes to U+0000...U+00FF directly instead of going through Foundation's
// string decoder, which rejects ranges containing NUL. Tag fields are routinely
// NUL padded (ID3v1, RIFF INFO), so this has to stay total on every platform.
private func latin1String<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(bytes.underestimatedCount)
    for byte in bytes {
        scalars.append(Unicode.Scalar(byte))
    }
    return String(scalars)
}

// MARK: - Text, numbers and genres

private func cleanText(_ value: String?) -> String? {
    guard var text = value else { return nil }
    if let nul = text.firstIndex(of: "\0") { text = String(text[..<nul]) }
    text = text.replacingOccurrences(of: "\u{FEFF}", with: "")
    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

private func decodeUTF16(_ input: [UInt8], defaultBigEndian: Bool) -> String? {
    var data = input
    var bigEndian = defaultBigEndian
    if data.count >= 2 {
        if data[0] == 0xFF, data[1] == 0xFE {
            bigEndian = false
            data.removeFirst(2)
        } else if data[0] == 0xFE, data[1] == 0xFF {
            bigEndian = true
            data.removeFirst(2)
        } else {
            // No BOM: infer endianness from where the zero bytes land in ASCII text.
            var zerosEven = 0
            var zerosOdd = 0
            var index = 0
            while index + 1 < data.count {
                if data[index] == 0 { zerosEven += 1 }
                if data[index + 1] == 0 { zerosOdd += 1 }
                index += 2
            }
            if zerosOdd > zerosEven { bigEndian = false }
        }
    }
    if data.count % 2 != 0 { data.removeLast() }
    return String(bytes: data, encoding: bigEndian ? .utf16BigEndian : .utf16LittleEndian)
}

private func id3Text(_ payload: [UInt8]) -> String? {
    guard let encoding = payload.first else { return nil }
    let body = Array(payload.dropFirst())
    switch encoding {
    case 0:
        return cleanText(latin1String(body))
    case 1:
        return cleanText(decodeUTF16(body, defaultBigEndian: false))
    case 2:
        return cleanText(decodeUTF16(body, defaultBigEndian: true))
    case 3:
        return cleanText(String(bytes: body, encoding: .utf8))
    default:
        return cleanText(latin1String(body))
    }
}

private func firstInteger(_ value: String) -> Int? {
    var digits = ""
    for character in value {
        if character.isNumber {
            digits.append(character)
        } else if !digits.isEmpty {
            break
        }
    }
    return digits.isEmpty ? nil : Int(digits)
}

private func positiveInteger(_ value: String) -> Int? {
    guard let number = firstInteger(value), number > 0, number < 10_000 else { return nil }
    return number
}

// Parses "03/12", "3 of 12", "3" into (number, total).
private func parsePosition(_ value: String?) -> (number: Int?, total: Int?) {
    guard let raw = cleanText(value) else { return (nil, nil) }
    let normalized = raw.replacingOccurrences(of: " of ", with: "/", options: .caseInsensitive)
    let parts = normalized.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    if parts.count == 2 {
        return (positiveInteger(String(parts[0])), positiveInteger(String(parts[1])))
    }
    return (positiveInteger(raw), nil)
}

private func parseYear(_ value: String?) -> Int? {
    guard let raw = cleanText(value) else { return nil }
    let characters = Array(raw)
    guard characters.count >= 4 else { return nil }
    var index = 0
    while index + 4 <= characters.count {
        if characters[index].isNumber,
           characters[index + 1].isNumber,
           characters[index + 2].isNumber,
           characters[index + 3].isNumber {
            let text = String(characters[index..<(index + 4)])
            if let year = Int(text), year >= 1000, year <= 2999 { return year }
        }
        index += 1
    }
    return nil
}

private let id3Genres: [String] = [
    "Blues|Classic Rock|Country|Dance|Disco|Funk|Grunge|Hip-Hop|Jazz|Metal",
    "New Age|Oldies|Other|Pop|R&B|Rap|Reggae|Rock|Techno|Industrial",
    "Alternative|Ska|Death Metal|Pranks|Soundtrack|Euro-Techno|Ambient|Trip-Hop|Vocal|Jazz+Funk",
    "Fusion|Trance|Classical|Instrumental|Acid|House|Game|Sound Clip|Gospel|Noise",
    "AlternRock|Bass|Soul|Punk|Space|Meditative|Instrumental Pop|Instrumental Rock|Ethnic|Gothic",
    "Darkwave|Techno-Industrial|Electronic|Pop-Folk|Eurodance|Dream|Southern Rock|Comedy|Cult|Gangsta",
    "Top 40|Christian Rap|Pop/Funk|Jungle|Native American|Cabaret|New Wave|Psychedelic|Rave|Showtunes",
    "Trailer|Lo-Fi|Tribal|Acid Punk|Acid Jazz|Polka|Retro|Musical|Rock & Roll|Hard Rock",
    "Folk|Folk-Rock|National Folk|Swing|Fast Fusion|Bebob|Latin|Revival|Celtic|Bluegrass",
    "Avantgarde|Gothic Rock|Progressive Rock|Psychedelic Rock|Symphonic Rock|Slow Rock|Big Band|Chorus",
    "Easy Listening|Acoustic|Humour|Speech|Chanson|Opera|Chamber Music|Sonata|Symphony|Booty Bass",
    "Primus|Porn Groove|Satire|Slow Jam|Club|Tango|Samba|Folklore|Ballad|Power Ballad",
    "Rhythmic Soul|Freestyle|Duet|Punk Rock|Drum Solo|A Cappella|Euro-House|Dance Hall|Goa|Drum & Bass",
    "Club-House|Hardcore|Terror|Indie|BritPop|Negerpunk|Polsk Punk|Beat|Christian Gangsta Rap",
    "Heavy Metal|Black Metal|Crossover|Contemporary Christian|Christian Rock|Merengue|Salsa",
    "Thrash Metal|Anime|JPop|Synthpop"
].joined(separator: "|").components(separatedBy: "|")

private func genreName(_ index: Int) -> String? {
    guard index >= 0, index < id3Genres.count else { return nil }
    return id3Genres[index]
}

private func normalizeGenre(_ value: String?) -> String? {
    guard let raw = cleanText(value) else { return nil }
    if raw.hasPrefix("("), let close = raw.firstIndex(of: ")") {
        let inside = String(raw[raw.index(after: raw.startIndex)..<close])
        let rest = String(raw[raw.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        if inside == "RX" { return rest.isEmpty ? "Remix" : rest }
        if inside == "CR" { return rest.isEmpty ? "Cover" : rest }
        if let index = Int(inside), let name = genreName(index) {
            if rest.isEmpty || rest.lowercased() == name.lowercased() { return name }
            return "\(name) \(rest)"
        }
    }
    if let index = Int(raw), let name = genreName(index) { return name }
    return raw
}

// MARK: - Artwork helpers

private struct ArtworkCandidate {
    let pictureType: Int
    let data: Data
    let mime: String?
}

private func preferredArtwork(_ candidates: [ArtworkCandidate]) -> (data: Data, mime: String?)? {
    guard !candidates.isEmpty else { return nil }
    let chosen = candidates.first(where: { $0.pictureType == 3 }) ?? candidates[0]
    return (chosen.data, chosen.mime)
}

private func normalizedMime(_ value: String?) -> String? {
    guard let raw = cleanText(value)?.lowercased() else { return nil }
    switch raw {
    case "image/jpg", "image/pjpeg", "jpg", "jpeg": return "image/jpeg"
    case "image/png", "png": return "image/png"
    case "image/webp", "webp": return "image/webp"
    case "image/gif", "gif": return "image/gif"
    case "image/bmp", "bmp": return "image/bmp"
    default: return raw.contains("/") ? raw : nil
    }
}

private func sniffImageMime(_ data: Data) -> String? {
    let bytes = [UInt8](data.prefix(12))
    if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF {
        return "image/jpeg"
    }
    if bytes.count >= 8, bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 {
        return "image/png"
    }
    if bytes.count >= 12,
       Array(bytes[0..<4]) == [0x52, 0x49, 0x46, 0x46],
       Array(bytes[8..<12]) == [0x57, 0x45, 0x42, 0x50] {
        return "image/webp"
    }
    if bytes.count >= 6,
       Array(bytes[0..<4]) == [0x47, 0x49, 0x46, 0x38] {
        return "image/gif"
    }
    if bytes.count >= 2, bytes[0] == 0x42, bytes[1] == 0x4D {
        return "image/bmp"
    }
    return nil
}

private func deunsynchronise(_ bytes: [UInt8]) -> [UInt8] {
    guard bytes.contains(0xFF) else { return bytes }
    var output: [UInt8] = []
    output.reserveCapacity(bytes.count)
    var index = 0
    while index < bytes.count {
        output.append(bytes[index])
        if bytes[index] == 0xFF, index + 1 < bytes.count, bytes[index + 1] == 0x00 {
            index += 2
        } else {
            index += 1
        }
    }
    return output
}

// MARK: - Tag merging

private func fillMissing(_ target: inout AudioTags, from source: AudioTags) {
    if target.title == nil { target.title = source.title }
    if target.artist == nil { target.artist = source.artist }
    if target.album == nil { target.album = source.album }
    if target.albumArtist == nil { target.albumArtist = source.albumArtist }
    if target.genre == nil { target.genre = source.genre }
    if target.trackNumber == nil { target.trackNumber = source.trackNumber }
    if target.trackTotal == nil { target.trackTotal = source.trackTotal }
    if target.discNumber == nil { target.discNumber = source.discNumber }
    if target.year == nil { target.year = source.year }
    if target.duration == nil { target.duration = source.duration }
    if target.sampleRate == nil { target.sampleRate = source.sampleRate }
    if target.bitDepth == nil { target.bitDepth = source.bitDepth }
    if target.channelCount == nil { target.channelCount = source.channelCount }
    if target.artwork == nil {
        target.artwork = source.artwork
        target.artworkMimeType = source.artworkMimeType
    }
}

// MARK: - ID3v2

private enum ID3Parser {

    // Returns decoded tags plus the number of bytes the tag occupies.
    static func parse(_ data: [UInt8]) -> (tags: AudioTags, consumed: Int)? {
        guard data.count >= 10, matches(data, at: 0, "ID3") else { return nil }
        let major = Int(data[3])
        guard major == 2 || major == 3 || major == 4 else { return nil }
        let flags = data[5]
        let size = Int(syncSafeValue(data, 6) ?? 0)
        let footer = (flags & 0x10) != 0 ? 10 : 0
        let consumed = min(data.count, 10 + size + footer)
        let bodyEnd = min(data.count, 10 + size)

        var bodyStart = 10
        if (flags & 0x40) != 0 {
            if major == 3, let extended = fixedU32BE(data, bodyStart) {
                bodyStart += 4 + Int(extended)
            } else if major == 4, let extended = syncSafeValue(data, bodyStart) {
                bodyStart += Int(extended)
            }
        }

        var tags = AudioTags()
        guard bodyStart >= 10, bodyStart <= bodyEnd else { return (tags, consumed) }
        var reader = ByteReader(data)
        guard reader.seek(to: bodyStart) else { return (tags, consumed) }

        let headerSize = major == 2 ? 6 : 10
        var front: ArtworkCandidate?
        var first: ArtworkCandidate?
        var frameCount = 0

        while reader.remaining >= headerSize, frameCount < 4096 {
            let idLength = major == 2 ? 3 : 4
            guard let id = reader.string(ascii: idLength), isValidFrameID(id) else { break }

            let frameSize: Int
            if major == 2 {
                guard let value = reader.u24be() else { break }
                frameSize = Int(value)
            } else if major == 3 {
                guard let value = reader.u32be() else { break }
                frameSize = Int(value)
            } else {
                guard let value = reader.syncSafe() else { break }
                frameSize = Int(value)
            }

            var frameFlags: UInt16 = 0
            if major >= 3 {
                guard let value = reader.u16be() else { break }
                frameFlags = value
            }
            guard frameSize >= 0, frameSize <= reader.remaining else { break }
            guard var payload = reader.bytes(frameSize) else { break }
            frameCount += 1
            if frameSize == 0 { continue }

            // Compression and encryption are not supported: the payload cannot be
            // decoded without the matching codec or key, so skip the frame whole.
            if major == 3, (frameFlags & 0x00C0) != 0 { continue }
            if major == 4, (frameFlags & 0x000C) != 0 { continue }

            if major == 3, (frameFlags & 0x0020) != 0, !payload.isEmpty {
                payload.removeFirst() // grouping identity byte
            }
            if major == 4 {
                if (frameFlags & 0x0040) != 0, !payload.isEmpty { payload.removeFirst() }
                if (frameFlags & 0x0002) != 0 { payload = deunsynchronise(payload) }
                if (frameFlags & 0x0001) != 0, payload.count >= 4 { payload.removeFirst(4) }
            }

            apply(
                id: id,
                payload: payload,
                major: major,
                tagUnsync: (flags & 0x80) != 0,
                tags: &tags,
                front: &front,
                first: &first
            )
        }

        if let artwork = preferredArtwork([front, first].compactMap({ $0 })) {
            tags.artwork = artwork.data
            tags.artworkMimeType = artwork.mime ?? sniffImageMime(artwork.data)
        }
        return (tags, consumed)
    }

    private static func isValidFrameID(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        for scalar in id.unicodeScalars {
            let value = scalar.value
            let valid = (value >= 0x41 && value <= 0x5A) || (value >= 0x30 && value <= 0x39)
            if !valid { return false }
        }
        return true
    }

    private static func apply(
        id: String,
        payload: [UInt8],
        major: Int,
        tagUnsync: Bool,
        tags: inout AudioTags,
        front: inout ArtworkCandidate?,
        first: inout ArtworkCandidate?
    ) {
        switch id {
        case "TIT2", "TT2":
            if tags.title == nil { tags.title = id3Text(payload) }
        case "TPE1", "TP1":
            if tags.artist == nil { tags.artist = id3Text(payload) }
        case "TALB", "TAL":
            if tags.album == nil { tags.album = id3Text(payload) }
        case "TPE2", "TP2":
            if tags.albumArtist == nil { tags.albumArtist = id3Text(payload) }
        case "TCON", "TCO":
            if tags.genre == nil { tags.genre = normalizeGenre(id3Text(payload)) }
        case "TRCK", "TRK":
            if tags.trackNumber == nil || tags.trackTotal == nil {
                let position = parsePosition(id3Text(payload))
                if tags.trackNumber == nil { tags.trackNumber = position.number }
                if tags.trackTotal == nil { tags.trackTotal = position.total }
            }
        case "TPOS", "TPA":
            if tags.discNumber == nil {
                tags.discNumber = parsePosition(id3Text(payload)).number
            }
        case "TDRC", "TYER", "TYE":
            if tags.year == nil { tags.year = parseYear(id3Text(payload)) }
        case "APIC", "PIC":
            var bytes = payload
            // Tag-level unsynchronisation is not decoded globally: frame sizes in
            // the stream still count the inserted bytes, and text payloads tolerate
            // them. Artwork is binary, so strip the 0xFF 0x00 pairs before decoding.
            if tagUnsync { bytes = deunsynchronise(bytes) }
            guard let candidate = parsePicture(bytes, version2: id == "PIC") else { break }
            if candidate.pictureType == 3 {
                if front == nil { front = candidate }
            } else if first == nil {
                first = candidate
            }
        default:
            break
        }
    }

    private static func parsePicture(_ payload: [UInt8], version2: Bool) -> ArtworkCandidate? {
        guard payload.count >= 6, let encoding = payload.first else { return nil }
        var index = 1
        var mime: String?

        if version2 {
            guard index + 3 <= payload.count else { return nil }
            let format = latin1String(payload[index..<(index + 3)]).lowercased()
            index += 3
            if format == "png" { mime = "image/png" }
            if format == "jpg" || format == "jpeg" { mime = "image/jpeg" }
        } else {
            guard let (mimeText, next) = readCString(payload, from: index) else { return nil }
            mime = normalizedMime(mimeText)
            index = next
        }

        guard index < payload.count else { return nil }
        let pictureType = Int(payload[index])
        index += 1
        guard let afterDescription = skipEncodedString(payload, from: index, encoding: encoding) else {
            return nil
        }
        index = afterDescription
        guard index < payload.count else { return nil }

        let image = Data(payload[index...])
        guard image.count >= minArtworkBytes, image.count <= maxArtworkBytes else { return nil }
        return ArtworkCandidate(pictureType: pictureType, data: image, mime: sniffImageMime(image) ?? mime)
    }

    private static func readCString(_ bytes: [UInt8], from start: Int) -> (String, Int)? {
        guard start >= 0, start <= bytes.count else { return nil }
        var index = start
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        let text = latin1String(bytes[start..<index])
        return (text, min(index + 1, bytes.count))
    }

    // Returns the index just past a terminator for the given ID3 text encoding.
    private static func skipEncodedString(_ bytes: [UInt8], from start: Int, encoding: UInt8) -> Int? {
        guard start >= 0, start <= bytes.count else { return nil }
        if encoding == 1 || encoding == 2 {
            var index = start
            while index + 1 < bytes.count {
                if bytes[index] == 0, bytes[index + 1] == 0 { return index + 2 }
                index += 2
            }
            return bytes.count
        }
        var index = start
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        return min(index + 1, bytes.count)
    }
}

// MARK: - MP3

private enum MP3Parser {

    private struct FrameHeader {
        let sampleRate: Double
        let channelCount: Int
        let samplesPerFrame: Int
        let frameLength: Int
        let version: Int
        let layer: Int
    }

    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        tags.isLossless = false

        var audioOffset: UInt64 = 0
        for _ in 0..<4 {
            guard let header = readFile(handle, at: audioOffset, count: 10),
                  header.count == 10,
                  matches(header, at: 0, "ID3") else { break }
            let size = UInt64(syncSafeValue(header, 6) ?? 0)
            let footer = (header[5] & 0x10) != 0 ? 10 : 0
            let skip = 10 + size + UInt64(footer)
            guard audioOffset + skip <= fileSize else { break }
            audioOffset += skip
        }

        if audioOffset > 0 {
            let length = Int(clamping: min(audioOffset, UInt64(maxMetadataBytes)))
            if let tagData = readFile(handle, at: 0, count: length),
               let parsed = ID3Parser.parse(tagData) {
                tags = parsed.tags
                tags.isLossless = false
            }
        }

        let scanCount = 128 * 1024
        if let scan = readFile(handle, at: audioOffset, count: scanCount), !scan.isEmpty {
            var index = 0
            var found: FrameHeader?
            var foundOffset = 0
            while index + 4 <= scan.count {
                if scan[index] == 0xFF, (scan[index + 1] & 0xE0) == 0xE0,
                   let frame = parseFrameHeader(scan, at: index) {
                    found = frame
                    foundOffset = index
                    break
                }
                index += 1
            }
            if let frame = found {
                tags.sampleRate = frame.sampleRate
                tags.channelCount = frame.channelCount
                if let seconds = xingDuration(scan, frameOffset: foundOffset, header: frame) {
                    tags.duration = seconds
                } else if let seconds = vbriDuration(scan, frameOffset: foundOffset, header: frame) {
                    tags.duration = seconds
                }
            }
        }

        if tags.title == nil || tags.artist == nil || tags.album == nil {
            let fallback = parseID3v1(handle: handle, fileSize: fileSize)
            fillMissing(&tags, from: fallback)
        }
        return tags
    }

    private static func parseFrameHeader(_ bytes: [UInt8], at index: Int) -> FrameHeader? {
        guard index >= 0, index + 4 <= bytes.count else { return nil }
        let second = bytes[index + 1]
        let third = bytes[index + 2]
        let fourth = bytes[index + 3]

        let versionBits = (second >> 3) & 0x03
        let layerBits = (second >> 1) & 0x03
        guard versionBits != 1, layerBits != 0 else { return nil }

        let bitrateIndex = Int((third >> 4) & 0x0F)
        let sampleIndex = Int((third >> 2) & 0x03)
        guard bitrateIndex != 0, bitrateIndex != 15, sampleIndex != 3 else { return nil }

        let version: Int
        switch versionBits {
        case 3: version = 1
        case 2: version = 2
        default: version = 25
        }
        let layer: Int
        switch layerBits {
        case 3: layer = 1
        case 2: layer = 2
        default: layer = 3
        }

        let sampleRates: [Double]
        if version == 1 {
            sampleRates = [44100, 48000, 32000]
        } else if version == 2 {
            sampleRates = [22050, 24000, 16000]
        } else {
            sampleRates = [11025, 12000, 8000]
        }
        let sampleRate = sampleRates[sampleIndex]

        let bitrates: [Int]
        if layer == 3 {
            bitrates = version == 1
                ? [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
                : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        } else if layer == 2 {
            bitrates = version == 1
                ? [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384]
                : [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
        } else {
            bitrates = version == 1
                ? [0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448]
                : [0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256]
        }

        let bitrate = bitrates[bitrateIndex] * 1000
        let padding = Int((third >> 1) & 0x01)
        guard sampleRate > 0, bitrate > 0 else { return nil }

        let frameLength: Int
        if layer == 1 {
            frameLength = (12 * bitrate / Int(sampleRate) + padding) * 4
        } else if layer == 3, version != 1 {
            frameLength = 72 * bitrate / Int(sampleRate) + padding
        } else {
            frameLength = 144 * bitrate / Int(sampleRate) + padding
        }
        guard frameLength >= 4, frameLength <= 8192 else { return nil }

        let channelMode = Int((fourth >> 6) & 0x03)
        let samplesPerFrame: Int
        if layer == 1 {
            samplesPerFrame = 384
        } else if layer == 3 {
            samplesPerFrame = version == 1 ? 1152 : 576
        } else {
            samplesPerFrame = 1152
        }
        return FrameHeader(
            sampleRate: sampleRate,
            channelCount: channelMode == 3 ? 1 : 2,
            samplesPerFrame: samplesPerFrame,
            frameLength: frameLength,
            version: version,
            layer: layer
        )
    }

    private static func xingDuration(_ bytes: [UInt8], frameOffset: Int, header: FrameHeader) -> Double? {
        guard frameOffset >= 0, frameOffset + 4 <= bytes.count else { return nil }
        let mono = header.channelCount == 1
        let sideInfo = header.version == 1 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        let candidates = [frameOffset + 4 + sideInfo, frameOffset + 36, frameOffset + 21]
        for offset in candidates {
            guard offset >= 0, offset + 12 <= bytes.count else { continue }
            guard matches(bytes, at: offset, "Xing") || matches(bytes, at: offset, "Info") else {
                continue
            }
            let flags = fixedU32BE(bytes, offset + 4) ?? 0
            guard (flags & 1) != 0 else { continue }
            guard let frames = fixedU32BE(bytes, offset + 8), frames > 0 else { continue }
            let seconds = Double(frames) * Double(header.samplesPerFrame) / header.sampleRate
            if seconds.isFinite, seconds > 0, seconds < 86_400 { return seconds }
        }
        return nil
    }

    private static func vbriDuration(_ bytes: [UInt8], frameOffset: Int, header: FrameHeader) -> Double? {
        let offset = frameOffset + 36
        guard offset >= 0, offset + 18 <= bytes.count else { return nil }
        guard matches(bytes, at: offset, "VBRI") else { return nil }
        guard let frames = fixedU32BE(bytes, offset + 14), frames > 0 else { return nil }
        let seconds = Double(frames) * Double(header.samplesPerFrame) / header.sampleRate
        if seconds.isFinite, seconds > 0, seconds < 86_400 { return seconds }
        return nil
    }

    private static func parseID3v1(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        guard fileSize >= 128,
              let data = readFile(handle, at: fileSize - 128, count: 128),
              data.count == 128,
              matches(data, at: 0, "TAG") else { return tags }

        func field(_ start: Int, _ length: Int) -> String? {
            cleanText(latin1String(data[start..<(start + length)]))
        }

        tags.title = field(3, 30)
        tags.artist = field(33, 30)
        tags.album = field(63, 30)
        tags.year = parseYear(field(93, 4))
        tags.genre = genreName(Int(data[127]))
        if data[125] == 0, data[126] != 0 {
            tags.trackNumber = Int(data[126])
        }
        return tags
    }
}

// MARK: - FLAC

private struct StreamInfo {
    let sampleRate: Double
    let channelCount: Int
    let bitDepth: Int
    let totalSamples: UInt64
}

private func fixedU64LE(_ bytes: [UInt8], _ index: Int) -> UInt64? {
    guard index >= 0, index + 8 <= bytes.count else { return nil }
    var value: UInt64 = 0
    for step in (0..<8).reversed() {
        value = (value << 8) | UInt64(bytes[index + step])
    }
    return value
}

// Decodes the 34-byte FLAC STREAMINFO block. The last eight bytes hold the
// 20-bit sample rate, 3-bit channels, 5-bit bit depth and 36-bit sample count.
private func decodeStreamInfo(_ bytes: [UInt8]) -> StreamInfo? {
    guard bytes.count >= 18 else { return nil }
    let packed = Array(bytes[10..<18])
    guard packed.count == 8 else { return nil }

    let sampleRate = UInt32(packed[0]) << 12
        | UInt32(packed[1]) << 4
        | UInt32(packed[2]) >> 4
    let channels = Int((packed[2] >> 1) & 0x07) + 1
    let bitDepth = Int(((packed[2] & 0x01) << 4) | (packed[3] >> 4)) + 1
    let totalSamples = UInt64(packed[3] & 0x0F) << 32
        | UInt64(packed[4]) << 24
        | UInt64(packed[5]) << 16
        | UInt64(packed[6]) << 8
        | UInt64(packed[7])

    guard sampleRate >= 1, sampleRate <= 1_000_000,
          bitDepth >= 1, bitDepth <= 32,
          channels >= 1, channels <= 64 else { return nil }

    return StreamInfo(
        sampleRate: Double(sampleRate),
        channelCount: channels,
        bitDepth: bitDepth,
        totalSamples: totalSamples
    )
}

private func parseFLACPicture(_ bytes: [UInt8]) -> ArtworkCandidate? {
    var reader = ByteReader(bytes)
    guard let type = reader.u32be(),
          let mimeLength = reader.u32be(),
          mimeLength <= 1024,
          let mimeBytes = reader.bytes(Int(mimeLength)),
          let descriptionLength = reader.u32be(),
          descriptionLength <= UInt32(maxMetadataBytes),
          reader.skip(Int(descriptionLength)),
          reader.skip(16), // width, height, depth, colour count
          let dataLength = reader.u32be() else { return nil }

    guard dataLength >= UInt32(minArtworkBytes), dataLength <= UInt32(maxArtworkBytes) else {
        return nil
    }
    guard let imageBytes = reader.bytes(Int(dataLength)) else { return nil }

    let mimeText = String(bytes: mimeBytes, encoding: .utf8)
        ?? latin1String(mimeBytes)
    let mime = normalizedMime(cleanText(mimeText))
    let image = Data(imageBytes)
    return ArtworkCandidate(
        pictureType: Int(type),
        data: image,
        mime: sniffImageMime(image) ?? mime
    )
}

private enum FLACParser {
    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        tags.isLossless = true

        var offset: UInt64 = 0
        var streamInfo: StreamInfo?
        var pictures: [ArtworkCandidate] = []

        // A handful of FLAC files carry an ID3v2 tag ahead of the native stream.
        if let head = readFile(handle, at: 0, count: 10),
           head.count == 10,
           matches(head, at: 0, "ID3") {
            let size = UInt64(syncSafeValue(head, 6) ?? 0)
            let footer = (head[5] & 0x10) != 0 ? 10 : 0
            let skip = 10 + size + UInt64(footer)
            if skip <= fileSize { offset = skip }
        }

        guard let magic = readFile(handle, at: offset, count: 4),
              magic.count == 4,
              matches(magic, at: 0, "fLaC") else {
            return tags
        }
        offset += 4

        var isLast = false
        var blockCount = 0
        while !isLast, offset + 4 <= fileSize, blockCount < 256 {
            guard let header = readFile(handle, at: offset, count: 4),
                  header.count == 4 else { break }
            isLast = (header[0] & 0x80) != 0
            let type = Int(header[0] & 0x7F)
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            offset += 4
            guard UInt64(length) <= fileSize - offset else { break }

            switch type {
            case 0:
                if length >= 18,
                   let data = readFile(handle, at: offset, count: min(length, 34)) {
                    streamInfo = decodeStreamInfo(data)
                }
            case 4:
                if length <= maxMetadataBytes,
                   let data = readFile(handle, at: offset, count: length) {
                    let parsed = VorbisComments.parse(data)
                    fillMissing(&tags, from: parsed.tags)
                    pictures.append(contentsOf: parsed.pictures)
                }
            case 6:
                if length <= maxArtworkBytes + 4096,
                   let data = readFile(handle, at: offset, count: length),
                   let picture = parseFLACPicture(data) {
                    pictures.append(picture)
                }
            default:
                break
            }
            offset += UInt64(length)
            blockCount += 1
        }

        if let info = streamInfo {
            tags.sampleRate = info.sampleRate
            tags.channelCount = info.channelCount
            tags.bitDepth = info.bitDepth
            if info.sampleRate > 0, info.totalSamples > 0 {
                tags.duration = Double(info.totalSamples) / info.sampleRate
            }
        }
        if let artwork = preferredArtwork(pictures) {
            tags.artwork = artwork.data
            tags.artworkMimeType = artwork.mime ?? sniffImageMime(artwork.data)
        }
        return tags
    }
}

// MARK: - Vorbis comments (FLAC, Ogg Vorbis, Opus)

private enum VorbisComments {

    struct Result {
        var tags = AudioTags()
        var pictures: [ArtworkCandidate] = []
    }

    static func parse(_ bytes: [UInt8]) -> Result {
        var result = Result()
        var reader = ByteReader(bytes)

        guard let vendorLength = reader.u32le(),
              vendorLength <= UInt32(maxMetadataBytes),
              reader.skip(Int(vendorLength)),
              let count = reader.u32le() else { return result }

        let commentCount = min(Int(count), 10_000)
        for _ in 0..<commentCount {
            guard let length = reader.u32le(),
                  length <= UInt32(maxMetadataBytes),
                  let raw = reader.bytes(Int(length)) else { break }
            let text = String(bytes: raw, encoding: .utf8)
                ?? latin1String(raw)
            guard let separator = text.firstIndex(of: "=") else { continue }
            let key = String(text[..<separator])
                .uppercased()
                .trimmingCharacters(in: .whitespaces)
            let value = String(text[text.index(after: separator)...])
            apply(key: key, value: value, result: &result)
        }
        return result
    }

    private static func apply(key: String, value: String, result: inout Result) {
        guard let cleaned = cleanText(value) else { return }
        switch key {
        case "TITLE":
            if result.tags.title == nil { result.tags.title = cleaned }
        case "ARTIST":
            if result.tags.artist == nil { result.tags.artist = cleaned }
        case "ALBUM":
            if result.tags.album == nil { result.tags.album = cleaned }
        case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST":
            if result.tags.albumArtist == nil { result.tags.albumArtist = cleaned }
        case "GENRE":
            if result.tags.genre == nil { result.tags.genre = cleaned }
        case "TRACKNUMBER":
            if result.tags.trackNumber == nil || result.tags.trackTotal == nil {
                let position = parsePosition(cleaned)
                if result.tags.trackNumber == nil { result.tags.trackNumber = position.number }
                if result.tags.trackTotal == nil { result.tags.trackTotal = position.total }
            }
        case "TRACKTOTAL", "TOTALTRACKS", "TOTALTRACK":
            if result.tags.trackTotal == nil {
                result.tags.trackTotal = positiveInteger(cleaned)
            }
        case "DISCNUMBER":
            if result.tags.discNumber == nil {
                result.tags.discNumber = parsePosition(cleaned).number
            }
        case "DATE", "YEAR":
            if result.tags.year == nil { result.tags.year = parseYear(cleaned) }
        case "METADATA_BLOCK_PICTURE":
            guard cleaned.utf8.count <= 20 * 1024 * 1024,
                  let decoded = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
                  let picture = parseFLACPicture([UInt8](decoded)) else { return }
            result.pictures.append(picture)
        default:
            break
        }
    }
}

// MARK: - Ogg Vorbis / Opus / FLAC

private enum OggParser {

    private enum Codec {
        case unknown
        case vorbis
        case opus
        case flac
    }

    private struct StreamHead {
        var codec: Codec = .unknown
        var sampleRate: Double = 0
        var channels: Int = 0
        var preSkip: Int = 0
        var bitDepth: Int?
        var totalSamples: UInt64 = 0
    }

    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        tags.isLossless = false

        var offset: UInt64 = 0
        var serial: UInt32?
        var packet: [UInt8] = []
        var packetIndex = 0
        var head = StreamHead()
        var gotComment = false

        while offset + 27 <= fileSize, offset < UInt64(maxOggHeaderBytes),
              packetIndex < 6, !gotComment {
            guard let header = readFile(handle, at: offset, count: 27),
                  header.count == 27,
                  matches(header, at: 0, "OggS") else { break }

            let segmentCount = Int(header[26])
            guard segmentCount > 0,
                  let table = readFile(handle, at: offset + 27, count: segmentCount),
                  table.count == segmentCount else { break }

            let payloadLength = table.reduce(0) { $0 + Int($1) }
            let payloadStart = offset + 27 + UInt64(segmentCount)
            guard payloadStart + UInt64(payloadLength) <= fileSize else { break }
            let pageSerial = fixedU32LE(header, 14) ?? 0

            if serial == nil { serial = pageSerial }
            if let currentSerial = serial, currentSerial == pageSerial,
               let payload = readFile(handle, at: payloadStart, count: payloadLength) {
                var cursor = 0
                for lace in table {
                    let length = Int(lace)
                    guard cursor + length <= payload.count else { break }
                    packet.append(contentsOf: payload[cursor..<(cursor + length)])
                    cursor += length
                    if length < 255 {
                        if packetIndex == 0 {
                            head = identify(packet)
                        } else if packetIndex == 1 {
                            if let body = commentPayload(packet, codec: head.codec) {
                                let parsed = VorbisComments.parse(body)
                                fillMissing(&tags, from: parsed.tags)
                                if let artwork = preferredArtwork(parsed.pictures) {
                                    tags.artwork = artwork.data
                                    tags.artworkMimeType = artwork.mime ?? sniffImageMime(artwork.data)
                                }
                            }
                            gotComment = true
                        }
                        packetIndex += 1
                        packet.removeAll(keepingCapacity: true)
                    }
                }
            }
            offset = payloadStart + UInt64(payloadLength)
        }

        if head.sampleRate > 0 { tags.sampleRate = head.sampleRate }
        if head.channels > 0 { tags.channelCount = head.channels }
        tags.bitDepth = head.bitDepth
        tags.isLossless = head.codec == .flac

        if head.totalSamples > 0, head.sampleRate > 0 {
            let seconds = Double(head.totalSamples) / head.sampleRate
            if seconds.isFinite, seconds > 0, seconds < 86_400 { tags.duration = seconds }
        } else if let granule = lastGranule(handle: handle, fileSize: fileSize, serial: serial) {
            let rate = head.sampleRate > 0 ? head.sampleRate : 48_000
            let skip = UInt64(head.preSkip)
            let frames = granule > skip ? granule - skip : 0
            if frames > 0 {
                let seconds = Double(frames) / rate
                if seconds.isFinite, seconds > 0, seconds < 86_400 { tags.duration = seconds }
            }
        }
        return tags
    }

    private static func identify(_ packet: [UInt8]) -> StreamHead {
        var head = StreamHead()

        if matches(packet, at: 0, "OpusHead"), packet.count >= 12 {
            head.codec = .opus
            head.sampleRate = 48_000
            head.channels = Int(packet[9])
            head.preSkip = Int(fixedU16LE(packet, 10) ?? 0)
            return head
        }

        if matches(packet, at: 0, "\u{01}vorbis"), packet.count >= 16 {
            head.codec = .vorbis
            head.channels = Int(packet[11])
            head.sampleRate = Double(fixedU32LE(packet, 12) ?? 0)
            return head
        }

        if packet.count >= 51, packet[0] == 0x7F, matches(packet, at: 1, "FLAC"),
           matches(packet, at: 9, "fLaC") {
            head.codec = .flac
            let streamInfoBytes = Array(packet[17..<51])
            if let info = decodeStreamInfo(streamInfoBytes) {
                head.sampleRate = info.sampleRate
                head.channels = info.channelCount
                head.bitDepth = info.bitDepth
                head.totalSamples = info.totalSamples
            }
            return head
        }

        return head
    }

    private static func commentPayload(_ packet: [UInt8], codec: Codec) -> [UInt8]? {
        switch codec {
        case .opus:
            guard matches(packet, at: 0, "OpusTags"), packet.count > 8 else { return nil }
            return Array(packet.dropFirst(8))
        case .vorbis:
            guard matches(packet, at: 0, "\u{03}vorbis"), packet.count > 7 else { return nil }
            return Array(packet.dropFirst(7))
        case .flac:
            guard packet.count >= 4 else { return nil }
            let type = packet[0] & 0x7F
            guard type == 4 else { return nil }
            let length = Int(packet[1]) << 16 | Int(packet[2]) << 8 | Int(packet[3])
            guard length <= packet.count - 4 else { return Array(packet.dropFirst(4)) }
            return Array(packet[4..<(4 + length)])
        case .unknown:
            return nil
        }
    }

    private static func lastGranule(handle: FileHandle, fileSize: UInt64, serial: UInt32?) -> UInt64? {
        guard let serial, fileSize >= 27 else { return nil }
        let tailLength = Int(min(fileSize, 128 * 1024))
        guard let tail = readFile(handle, at: fileSize - UInt64(tailLength), count: tailLength),
              tail.count >= 27 else { return nil }

        var index = tail.count - 27
        while index >= 0 {
            if matches(tail, at: index, "OggS") {
                let pageSerial = fixedU32LE(tail, index + 14) ?? 0
                if pageSerial == serial, let granule = fixedU64LE(tail, index + 6) {
                    return granule
                }
            }
            index -= 1
        }
        return nil
    }
}

// MARK: - MP4 / M4A / ALAC

private struct AtomRange {
    let type: String
    let contentStart: UInt64
    let end: UInt64
}

private func fixedF64BE(_ bytes: [UInt8], _ index: Int) -> Double? {
    guard let bits = fixedU64BE(bytes, index) else { return nil }
    return Double(bitPattern: bits)
}

private func atomChildren(handle: FileHandle, start: UInt64, end: UInt64) -> [AtomRange] {
    guard start < end else { return [] }
    var atoms: [AtomRange] = []
    var offset = start
    var count = 0

    while offset + 8 <= end, count < 4096 {
        guard let header = readFile(handle, at: offset, count: 8), header.count == 8 else {
            break
        }
        var size = UInt64(fixedU32BE(header, 0) ?? 0)
        let type = fourCC(header, 4)
        var headerLength: UInt64 = 8

        if size == 1 {
            guard let extended = readFile(handle, at: offset + 8, count: 8),
                  extended.count == 8,
                  let value = fixedU64BE(extended, 0) else { break }
            size = value
            headerLength = 16
        } else if size == 0 {
            size = end - offset
        }

        guard size >= headerLength, size <= end - offset else { break }
        atoms.append(AtomRange(
            type: type,
            contentStart: offset + headerLength,
            end: offset + size
        ))
        offset += size
        count += 1
    }
    return atoms
}

private enum MP4Parser {

    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        guard fileSize >= 8 else { return tags }

        let top = atomChildren(handle: handle, start: 0, end: fileSize)
        guard let moov = top.first(where: { $0.type == "moov" }) else { return tags }
        let children = atomChildren(handle: handle, start: moov.contentStart, end: moov.end)

        if let mvhd = children.first(where: { $0.type == "mvhd" }),
           let seconds = movieDuration(handle: handle, atom: mvhd) {
            tags.duration = seconds
        }

        var metadataContainer: AtomRange?
        if let udta = children.first(where: { $0.type == "udta" }) {
            metadataContainer = udta
        }
        if let meta = children.first(where: { $0.type == "meta" }) {
            if let ilst = findIlst(handle: handle, meta: meta) {
                readIlst(handle: handle, ilst: ilst, tags: &tags)
            }
        }
        if let udta = metadataContainer,
           let meta = atomChildren(handle: handle, start: udta.contentStart, end: udta.end)
               .first(where: { $0.type == "meta" }),
           let ilst = findIlst(handle: handle, meta: meta) {
            readIlst(handle: handle, ilst: ilst, tags: &tags)
        }

        for trak in children where trak.type == "trak" {
            guard let entry = audioSampleEntry(handle: handle, trak: trak) else { continue }
            applySampleEntry(handle: handle, entry: entry, tags: &tags)
            break
        }
        return tags
    }

    private static func findIlst(handle: FileHandle, meta: AtomRange) -> AtomRange? {
        // 'meta' is a full box: four bytes of version/flags precede its children.
        if meta.end > meta.contentStart + 4 {
            let shifted = atomChildren(handle: handle, start: meta.contentStart + 4, end: meta.end)
            if let ilst = shifted.first(where: { $0.type == "ilst" }) { return ilst }
        }
        let direct = atomChildren(handle: handle, start: meta.contentStart, end: meta.end)
        return direct.first(where: { $0.type == "ilst" })
    }

    private static func movieDuration(handle: FileHandle, atom: AtomRange) -> Double? {
        let length = Int(min(atom.end - atom.contentStart, 64))
        guard length >= 20,
              let data = readFile(handle, at: atom.contentStart, count: length) else {
            return nil
        }
        let version = data[0]
        let timescale: UInt32
        let duration: Double

        if version == 1 {
            guard data.count >= 32,
                  let scale = fixedU32BE(data, 20),
                  let value = fixedU64BE(data, 24) else { return nil }
            timescale = scale
            duration = Double(value)
        } else {
            guard let scale = fixedU32BE(data, 12),
                  let value = fixedU32BE(data, 16) else { return nil }
            timescale = scale
            duration = Double(value)
        }

        guard timescale > 0, duration > 0 else { return nil }
        let seconds = duration / Double(timescale)
        guard seconds.isFinite, seconds > 0, seconds < 86_400 else { return nil }
        return seconds
    }

    private static func readIlst(handle: FileHandle, ilst: AtomRange, tags: inout AudioTags) {
        let items = atomChildren(handle: handle, start: ilst.contentStart, end: ilst.end)
        for item in items {
            switch item.type {
            case "\u{00A9}nam":
                if tags.title == nil { tags.title = textValue(handle: handle, atom: item) }
            case "\u{00A9}ART":
                if tags.artist == nil { tags.artist = textValue(handle: handle, atom: item) }
            case "\u{00A9}alb":
                if tags.album == nil { tags.album = textValue(handle: handle, atom: item) }
            case "aART":
                if tags.albumArtist == nil {
                    tags.albumArtist = textValue(handle: handle, atom: item)
                }
            case "\u{00A9}gen":
                if tags.genre == nil { tags.genre = textValue(handle: handle, atom: item) }
            case "gnre":
                if tags.genre == nil,
                   let payload = dataPayload(handle: handle, atom: item, cap: 64),
                   let index = fixedU16BE(payload.bytes, 0), index > 0 {
                    tags.genre = genreName(Int(index) - 1)
                }
            case "trkn":
                if let payload = dataPayload(handle: handle, atom: item, cap: 64),
                   payload.bytes.count >= 6,
                   let number = fixedU16BE(payload.bytes, 2), number > 0 {
                    tags.trackNumber = Int(number)
                    if let total = fixedU16BE(payload.bytes, 4), total > 0 {
                        tags.trackTotal = Int(total)
                    }
                }
            case "disk":
                if let payload = dataPayload(handle: handle, atom: item, cap: 64),
                   payload.bytes.count >= 6,
                   let number = fixedU16BE(payload.bytes, 2), number > 0 {
                    tags.discNumber = Int(number)
                }
            case "\u{00A9}day":
                if tags.year == nil {
                    tags.year = parseYear(textValue(handle: handle, atom: item))
                }
            case "covr":
                if tags.artwork == nil {
                    readCover(handle: handle, atom: item, tags: &tags)
                }
            default:
                break
            }
        }
    }

    private static func textValue(handle: FileHandle, atom: AtomRange) -> String? {
        let length = Int(min(atom.end - atom.contentStart, 1024 * 1024))
        guard length >= 8,
              let payload = readFile(handle, at: atom.contentStart, count: length) else {
            return nil
        }

        if payload.count >= 16, fourCC(payload, 4) == "data" {
            let kind = fixedU32BE(payload, 8) ?? 0
            let value = Array(payload[16...])
            if kind == 2 {
                return cleanText(decodeUTF16(value, defaultBigEndian: true))
            }
            return cleanText(String(bytes: value, encoding: .utf8))
                ?? cleanText(latin1String(value))
        }
        return cleanText(String(bytes: payload, encoding: .utf8))
            ?? cleanText(latin1String(payload))
    }

    private static func dataPayload(
        handle: FileHandle,
        atom: AtomRange,
        cap: Int
    ) -> (kind: UInt32, bytes: [UInt8])? {
        let length = Int(min(atom.end - atom.contentStart, UInt64(cap)))
        guard length >= 8,
              let payload = readFile(handle, at: atom.contentStart, count: length) else {
            return nil
        }
        guard payload.count >= 16, fourCC(payload, 4) == "data" else {
            return (0, payload)
        }
        let kind = fixedU32BE(payload, 8) ?? 0
        return (kind, Array(payload[16...]))
    }

    private static func readCover(handle: FileHandle, atom: AtomRange, tags: inout AudioTags) {
        guard let payload = dataPayload(handle: handle, atom: atom, cap: maxArtworkBytes + 64) else {
            return
        }
        let image = Data(payload.bytes)
        guard image.count >= minArtworkBytes, image.count <= maxArtworkBytes else { return }

        var mime = sniffImageMime(image)
        if mime == nil {
            if payload.kind == 13 { mime = "image/jpeg" }
            if payload.kind == 14 { mime = "image/png" }
        }
        tags.artwork = image
        tags.artworkMimeType = mime
    }

    private static func audioSampleEntry(handle: FileHandle, trak: AtomRange) -> AtomRange? {
        guard let mdia = atomChildren(handle: handle, start: trak.contentStart, end: trak.end)
                .first(where: { $0.type == "mdia" }) else { return nil }
        guard let minf = atomChildren(handle: handle, start: mdia.contentStart, end: mdia.end)
                .first(where: { $0.type == "minf" }) else { return nil }
        guard let stbl = atomChildren(handle: handle, start: minf.contentStart, end: minf.end)
                .first(where: { $0.type == "stbl" }) else { return nil }
        guard let stsd = atomChildren(handle: handle, start: stbl.contentStart, end: stbl.end)
                .first(where: { $0.type == "stsd" }) else { return nil }

        // stsd is a full box (version/flags) followed by an entry count.
        guard stsd.contentStart + 8 <= stsd.end else { return nil }
        let entries = atomChildren(handle: handle, start: stsd.contentStart + 8, end: stsd.end)
        return entries.first
    }

    private static func applySampleEntry(
        handle: FileHandle,
        entry: AtomRange,
        tags: inout AudioTags
    ) {
        let format = entry.type
        let length = Int(min(entry.end - entry.contentStart, 256))
        guard length >= 28,
              let header = readFile(handle, at: entry.contentStart, count: length) else {
            return
        }

        let version = fixedU16BE(header, 8) ?? 0
        var channels = Int(fixedU16BE(header, 16) ?? 0)
        var sampleRate = Double((fixedU32BE(header, 24) ?? 0) >> 16)

        var childOffset = 28
        if version == 1 {
            childOffset = 44
        } else if version == 2, header.count >= 48 {
            childOffset = 64
            sampleRate = fixedF64BE(header, 32) ?? sampleRate
            channels = Int(fixedU32BE(header, 40) ?? 0)
        }

        switch format {
        case "alac":
            tags.isLossless = true
            tags.bitDepth = nil
        case "fLaC":
            tags.isLossless = true
            tags.bitDepth = nil
        default:
            tags.isLossless = false
            tags.bitDepth = nil
        }

        if channels > 0 { tags.channelCount = channels }
        if sampleRate > 0 { tags.sampleRate = sampleRate }

        guard entry.end - entry.contentStart >= UInt64(childOffset),
              childOffset > 0 else { return }
        let childStart = entry.contentStart + UInt64(childOffset)
        let children = atomChildren(handle: handle, start: childStart, end: entry.end)

        switch format {
        case "alac":
            if let cookie = findChild(handle: handle, atoms: children, type: "alac") {
                applyALACCookie(handle: handle, atom: cookie, tags: &tags)
            }
        case "fLaC":
            if let dfLa = findChild(handle: handle, atoms: children, type: "dfLa") {
                let size = Int(min(dfLa.end - dfLa.contentStart, 64))
                if size >= 38,
                   let data = readFile(handle, at: dfLa.contentStart, count: size),
                   data.count >= 38 {
                    let streamInfo = Array(data[4..<38])
                    if let info = decodeStreamInfo(streamInfo) {
                        tags.sampleRate = info.sampleRate
                        tags.channelCount = info.channelCount
                        tags.bitDepth = info.bitDepth
                        if info.totalSamples > 0 {
                            tags.duration = Double(info.totalSamples) / info.sampleRate
                        }
                    }
                }
            }
        default:
            break
        }
    }

    private static func findChild(
        handle: FileHandle,
        atoms: [AtomRange],
        type: String
    ) -> AtomRange? {
        if let match = atoms.first(where: { $0.type == type }) { return match }
        for atom in atoms where atom.type == "wave" {
            let inner = atomChildren(handle: handle, start: atom.contentStart, end: atom.end)
            if let match = inner.first(where: { $0.type == type }) { return match }
        }
        return nil
    }

    private static func applyALACCookie(
        handle: FileHandle,
        atom: AtomRange,
        tags: inout AudioTags
    ) {
        let length = Int(min(atom.end - atom.contentStart, 64))
        guard length >= 28,
              let cookie = readFile(handle, at: atom.contentStart, count: length),
              cookie.count >= 28 else {
            return
        }
        let bitDepth = Int(cookie[9])
        let channels = Int(cookie[13])
        let sampleRate = Double(fixedU32BE(cookie, 24) ?? 0)

        if bitDepth >= 1, bitDepth <= 64 { tags.bitDepth = bitDepth }
        if channels > 0 { tags.channelCount = channels }
        if sampleRate > 0 { tags.sampleRate = sampleRate }
    }
}

// MARK: - WAV

private func parseRIFFInfo(_ bytes: [UInt8]) -> [String: String] {
    var result: [String: String] = [:]
    guard bytes.count >= 4, matches(bytes, at: 0, "INFO") else { return result }
    var offset = 4
    var count = 0
    while offset + 8 <= bytes.count, count < 256 {
        let id = fourCC(bytes, offset)
        let size = Int(fixedU32LE(bytes, offset + 4) ?? 0)
        let start = offset + 8
        guard size >= 0, size <= bytes.count - start else { break }
        let valueBytes = Array(bytes[start..<(start + size)])
        let text = String(bytes: valueBytes, encoding: .utf8)
            ?? latin1String(valueBytes)
        if let cleaned = cleanText(text) { result[id] = cleaned }
        offset = start + size + (size & 1)
        count += 1
    }
    return result
}

private enum WAVParser {
    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        guard fileSize >= 12,
              let header = readFile(handle, at: 0, count: 12),
              header.count == 12,
              matches(header, at: 0, "RIFF"),
              matches(header, at: 8, "WAVE") else { return tags }

        var formatTag: UInt16 = 0
        var channels = 0
        var sampleRate = 0.0
        var byteRate: UInt32 = 0
        var blockAlign: UInt16 = 0
        var bitsPerSample = 0
        var dataSize: UInt32 = 0
        var sawData = false
        var offset: UInt64 = 12
        var chunkCount = 0

        while offset + 8 <= fileSize, chunkCount < 512 {
            guard let chunkHeader = readFile(handle, at: offset, count: 8),
                  chunkHeader.count == 8 else { break }
            let id = fourCC(chunkHeader, 0)
            let chunkSize = fixedU32LE(chunkHeader, 4) ?? 0
            let dataStart = offset + 8
            guard UInt64(chunkSize) <= fileSize - dataStart else { break }

            switch id {
            case "fmt ":
                let length = min(Int(chunkSize), 64)
                if length >= 16, let data = readFile(handle, at: dataStart, count: length) {
                    formatTag = fixedU16LE(data, 0) ?? 0
                    channels = Int(fixedU16LE(data, 2) ?? 0)
                    sampleRate = Double(fixedU32LE(data, 4) ?? 0)
                    byteRate = fixedU32LE(data, 8) ?? 0
                    blockAlign = fixedU16LE(data, 12) ?? 0
                    bitsPerSample = Int(fixedU16LE(data, 14) ?? 0)
                    if formatTag == 0xFFFE, data.count >= 26 {
                        formatTag = fixedU16LE(data, 24) ?? 0
                    }
                }
            case "data":
                dataSize = chunkSize
                sawData = true
            case "LIST":
                let length = min(Int(chunkSize), 1024 * 1024)
                if length >= 4, let data = readFile(handle, at: dataStart, count: length) {
                    let info = parseRIFFInfo(data)
                    if tags.title == nil { tags.title = info["INAM"] }
                    if tags.artist == nil { tags.artist = info["IART"] }
                    if tags.album == nil { tags.album = info["IPRD"] }
                    if tags.genre == nil { tags.genre = info["IGNR"] }
                    if tags.year == nil { tags.year = parseYear(info["ICRD"]) }
                    if tags.trackNumber == nil {
                        let position = parsePosition(info["ITRK"])
                        tags.trackNumber = position.number
                        tags.trackTotal = position.total
                    }
                }
            case "id3 ", "ID3 ":
                let length = min(Int(chunkSize), maxMetadataBytes)
                if let data = readFile(handle, at: dataStart, count: length),
                   let parsed = ID3Parser.parse(data) {
                    fillMissing(&tags, from: parsed.tags)
                }
            default:
                break
            }

            offset = dataStart + UInt64(chunkSize) + UInt64(chunkSize & 1)
            chunkCount += 1
        }

        let lossless = formatTag == 1 || formatTag == 3
        tags.isLossless = lossless
        if channels > 0 { tags.channelCount = channels }
        if sampleRate > 0 { tags.sampleRate = sampleRate }
        if lossless, bitsPerSample > 0 { tags.bitDepth = bitsPerSample }

        if sawData, byteRate > 0 {
            tags.duration = Double(dataSize) / Double(byteRate)
        } else if sawData, blockAlign > 0, sampleRate > 0 {
            tags.duration = Double(dataSize / UInt32(blockAlign)) / sampleRate
        }
        return tags
    }
}

// MARK: - AIFF / AIFC

private func extended80(_ bytes: [UInt8]) -> Double? {
    guard bytes.count >= 10 else { return nil }
    let negative = (bytes[0] & 0x80) != 0
    let exponent = Int(bytes[0] & 0x7F) << 8 | Int(bytes[1])
    var mantissa: UInt64 = 0
    for index in 2..<10 {
        mantissa = (mantissa << 8) | UInt64(bytes[index])
    }
    if exponent == 0, mantissa == 0 { return 0 }
    if exponent == 0x7FFF { return nil }
    let magnitude = Double(mantissa) * pow(2.0, Double(exponent - 16383 - 63))
    let value = negative ? -magnitude : magnitude
    guard value.isFinite, value > 0 else { return nil }
    return value
}

private func textChunk(handle: FileHandle, at offset: UInt64, size: UInt32) -> String? {
    let length = min(Int(size), 64 * 1024)
    guard length > 0, let data = readFile(handle, at: offset, count: length) else {
        return nil
    }
    return cleanText(String(bytes: data, encoding: .utf8))
        ?? cleanText(latin1String(data))
}

private enum AIFFParser {
    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        tags.isLossless = true

        guard fileSize >= 12,
              let header = readFile(handle, at: 0, count: 12),
              header.count == 12,
              matches(header, at: 0, "FORM"),
              matches(header, at: 8, "AIFF") || matches(header, at: 8, "AIFC") else {
            return tags
        }

        var channels = 0
        var frames: UInt32 = 0
        var sampleSize = 0
        var sampleRate = 0.0
        var sawSoundData = false
        var offset: UInt64 = 12
        var chunkCount = 0

        while offset + 8 <= fileSize, chunkCount < 512 {
            guard let chunkHeader = readFile(handle, at: offset, count: 8),
                  chunkHeader.count == 8 else { break }
            let id = fourCC(chunkHeader, 0)
            let chunkSize = fixedU32BE(chunkHeader, 4) ?? 0
            let dataStart = offset + 8
            guard UInt64(chunkSize) <= fileSize - dataStart else { break }

            switch id {
            case "COMM":
                let length = min(Int(chunkSize), 64)
                if length >= 18, let data = readFile(handle, at: dataStart, count: length),
                   data.count >= 18 {
                    channels = Int(fixedU16BE(data, 0) ?? 0)
                    frames = fixedU32BE(data, 2) ?? 0
                    sampleSize = Int(fixedU16BE(data, 6) ?? 0)
                    sampleRate = extended80(Array(data[8..<18])) ?? 0
                }
            case "SSND":
                sawSoundData = true
            case "NAME":
                if tags.title == nil {
                    tags.title = textChunk(handle: handle, at: dataStart, size: chunkSize)
                }
            case "AUTH":
                if tags.artist == nil {
                    tags.artist = textChunk(handle: handle, at: dataStart, size: chunkSize)
                }
            case "ANNO":
                // AudioTags has no free-form comment field; the chunk is still
                // consumed so the walker stays aligned and the parse is complete.
                _ = textChunk(handle: handle, at: dataStart, size: chunkSize)
            case "ID3 ":
                let length = min(Int(chunkSize), maxMetadataBytes)
                if let data = readFile(handle, at: dataStart, count: length),
                   let parsed = ID3Parser.parse(data) {
                    fillMissing(&tags, from: parsed.tags)
                }
            default:
                break
            }

            offset = dataStart + UInt64(chunkSize) + UInt64(chunkSize & 1)
            chunkCount += 1
        }

        if channels > 0 { tags.channelCount = channels }
        if sampleSize > 0 { tags.bitDepth = sampleSize }
        if sampleRate > 0 { tags.sampleRate = sampleRate }
        if sawSoundData, frames > 0, sampleRate > 0 {
            tags.duration = Double(frames) / sampleRate
        }
        return tags
    }
}

// MARK: - CAF

private enum CAFParser {
    static func parse(handle: FileHandle, fileSize: UInt64) -> AudioTags {
        var tags = AudioTags()
        guard fileSize >= 8,
              let header = readFile(handle, at: 0, count: 8),
              header.count == 8,
              matches(header, at: 0, "caff") else { return tags }

        var sampleRate = 0.0
        var channels = 0
        var bitsPerChannel = 0
        var formatID = ""
        var bytesPerPacket: UInt32 = 0
        var framesPerPacket: UInt32 = 0
        var dataBytes: UInt64 = 0
        var sawData = false
        var offset: UInt64 = 8
        var chunkCount = 0

        while offset + 12 <= fileSize, chunkCount < 512 {
            guard let chunkHeader = readFile(handle, at: offset, count: 12),
                  chunkHeader.count == 12 else { break }
            let id = fourCC(chunkHeader, 0)
            guard let signedSize = fixedI64BE(chunkHeader, 4) else { break }
            let dataStart = offset + 12
            let size: UInt64
            if signedSize == -1 {
                size = fileSize - dataStart
            } else if signedSize >= 0 {
                size = UInt64(signedSize)
            } else {
                break
            }
            guard size <= fileSize - dataStart else { break }

            switch id {
            case "desc":
                if size >= 32, let data = readFile(handle, at: dataStart, count: 32) {
                    sampleRate = fixedF64BE(data, 0) ?? 0
                    formatID = fourCC(data, 8)
                    bytesPerPacket = fixedU32BE(data, 16) ?? 0
                    framesPerPacket = fixedU32BE(data, 20) ?? 0
                    channels = Int(fixedU32BE(data, 24) ?? 0)
                    bitsPerChannel = Int(fixedU32BE(data, 28) ?? 0)
                }
            case "data":
                sawData = true
                dataBytes = size > 4 ? size - 4 : 0
            default:
                break
            }

            offset = dataStart + size
            chunkCount += 1
        }

        let lossless = formatID == "lpcm" || formatID == "alac"
        tags.isLossless = lossless
        if channels > 0 { tags.channelCount = channels }
        if sampleRate > 0 { tags.sampleRate = sampleRate }
        if lossless, bitsPerChannel > 0 { tags.bitDepth = bitsPerChannel }

        if sawData, sampleRate > 0 {
            if bytesPerPacket > 0, framesPerPacket > 0 {
                let packets = dataBytes / UInt64(bytesPerPacket)
                tags.duration = Double(packets) * Double(framesPerPacket) / sampleRate
            } else if channels > 0, bitsPerChannel > 0 {
                let bytesPerFrame = UInt64(channels) * UInt64((bitsPerChannel + 7) / 8)
                if bytesPerFrame > 0 {
                    tags.duration = Double(dataBytes / bytesPerFrame) / sampleRate
                }
            }
        }
        return tags
    }
}

// MARK: - Final sanitation

private func sanitized(_ input: AudioTags) -> AudioTags {
    var tags = input

    tags.title = cleanText(tags.title)
    tags.artist = cleanText(tags.artist)
    tags.album = cleanText(tags.album)
    tags.albumArtist = cleanText(tags.albumArtist)
    tags.genre = cleanText(tags.genre)

    if let value = tags.trackNumber, value <= 0 || value > 9999 { tags.trackNumber = nil }
    if let value = tags.trackTotal, value <= 0 || value > 9999 { tags.trackTotal = nil }
    if let value = tags.discNumber, value <= 0 || value > 9999 { tags.discNumber = nil }
    if let value = tags.year, value < 1000 || value > 2999 { tags.year = nil }

    if let value = tags.duration {
        if !value.isFinite || value <= 0 || value > 604_800 { tags.duration = nil }
    }
    if let value = tags.sampleRate {
        if !value.isFinite || value < 1 || value > 1_000_000 { tags.sampleRate = nil }
    }
    if let value = tags.bitDepth, value < 1 || value > 64 { tags.bitDepth = nil }
    if let value = tags.channelCount, value < 1 || value > 64 { tags.channelCount = nil }

    if let artwork = tags.artwork {
        if artwork.count < minArtworkBytes || artwork.count > maxArtworkBytes {
            tags.artwork = nil
            tags.artworkMimeType = nil
        } else {
            tags.artworkMimeType = sniffImageMime(artwork) ?? normalizedMime(tags.artworkMimeType)
        }
    } else {
        tags.artworkMimeType = nil
    }
    return tags
}


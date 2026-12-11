import Foundation

/// One displayed line. A nil timestamp represents an unsynchronised text file.
struct LyricsLine: Equatable {
    let time: TimeInterval?
    let text: String
}

struct ParsedLyrics: Equatable {
    let lines: [LyricsLine]
    /// Offset declared by the LRC file, in seconds. Positive values delay a line.
    let offset: TimeInterval

    var isSynchronized: Bool { lines.contains { $0.time != nil } }

    /// Returns the latest timed line whose effective timestamp has passed.
    func activeIndex(at playbackTime: TimeInterval, userOffset: TimeInterval = 0) -> Int? {
        guard playbackTime.isFinite, userOffset.isFinite else { return nil }
        return lines.indices.last { index in
            guard let time = lines[index].time else { return false }
            return time + offset + userOffset <= playbackTime
        }
    }
}

enum LyricsParser {
    static func parse(_ contents: String, isLRC: Bool) -> ParsedLyrics {
        let contents = contents.replacingOccurrences(of: "\u{FEFF}", with: "")
        guard isLRC else {
            let lines = contents.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { LyricsLine(time: nil, text: $0) }
            return ParsedLyrics(lines: lines, offset: 0)
        }

        var timed: [(order: Int, line: LyricsLine)] = []
        var plain: [LyricsLine] = []
        var offset: TimeInterval = 0
        for rawLine in contents.components(separatedBy: .newlines) {
            var remainder = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if remainder.lowercased().hasPrefix("[offset:"), remainder.hasSuffix("]") {
                let value = remainder.dropFirst(8).dropLast()
                if let milliseconds = Double(value), milliseconds.isFinite {
                    offset = milliseconds / 1000
                }
                continue
            }
            var timestamps: [TimeInterval] = []
            while remainder.first == "[", let close = remainder.firstIndex(of: "]") {
                let tag = String(remainder[remainder.index(after: remainder.startIndex)..<close])
                guard let timestamp = timestamp(tag) else { break }
                timestamps.append(timestamp)
                remainder = String(remainder[remainder.index(after: close)...])
            }
            let text = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if timestamps.isEmpty {
                // LRC metadata tags are not lyrics.
                if !text.hasPrefix("[") { plain.append(LyricsLine(time: nil, text: text)) }
            } else {
                for time in timestamps {
                    timed.append((timed.count, LyricsLine(time: time, text: text)))
                }
            }
        }
        timed.sort { lhs, rhs in
            let left = lhs.line.time ?? 0
            let right = rhs.line.time ?? 0
            return left == right ? lhs.order < rhs.order : left < right
        }
        return ParsedLyrics(lines: timed.isEmpty ? plain : timed.map(\.line), offset: offset)
    }

    private static func timestamp(_ value: String) -> TimeInterval? {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), minutes >= 0,
              let seconds = Double(parts[1]), seconds.isFinite, seconds >= 0, seconds < 60 else {
            return nil
        }
        return Double(minutes) * 60 + seconds
    }
}

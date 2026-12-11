import Foundation

// Standalone test executable: swiftc App/Sources/LyricsParser.swift Tests/LyricsParserTests.swift -o lyrics-tests
@main
enum LyricsParserTests {
    static func main() {
        let lyrics = LyricsParser.parse("""
        [ti:Example]
        [offset:500]
        [00:02.00][00:04.50]Hello
        [00:01.00]First
        """, isLRC: true)
        precondition(lyrics.lines.map(\.text) == ["First", "Hello", "Hello"])
        precondition(lyrics.offset == 0.5)
        precondition(lyrics.activeIndex(at: 1.49) == nil)
        precondition(lyrics.activeIndex(at: 1.5) == 0)
        precondition(lyrics.activeIndex(at: 2.0, userOffset: -0.5) == 1)
        let plain = LyricsParser.parse("First\n\nSecond", isLRC: false)
        precondition(!plain.isSynchronized && plain.lines.count == 2)
        precondition(plain.activeIndex(at: 5) == nil)
        let invalid = LyricsParser.parse("[00:99.00]Invalid\n[ar:Artist]", isLRC: true)
        precondition(invalid.lines.isEmpty)
        let bom = LyricsParser.parse("\u{FEFF}[00:00.00]Start\n[offset:-250]", isLRC: true)
        precondition(bom.lines.count == 1 && bom.activeIndex(at: 0) == 0 && bom.offset == -0.25)
        precondition(bom.activeIndex(at: .nan) == nil)
        print("LyricsParser tests passed")
    }
}

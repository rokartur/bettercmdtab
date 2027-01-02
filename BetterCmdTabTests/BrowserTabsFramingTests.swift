import Foundation
import Testing
@testable import BetterCmdTab

@Suite("Browser tab AppleScript framing")
@MainActor
struct BrowserTabsFramingTests {
    // Run only the production handler with local lists, without a browser or Automation permission.
    private func run(_ body: String) throws -> String {
        let script = try #require(NSAppleScript(source: """
        \(body)
        \(BrowserTabs.framedTabsHandler)
        """))
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        try #require(error == nil)
        return try #require(result.stringValue)
    }

    @Test("keeps blank and repeated titles, unusual URLs and embedded separators byte for byte")
    func preservesFields() throws {
        let result = try run("""
        set tabTitles to {"", "A, B", "A, B", "雪 🐈‍⬛" & linefeed & "Café", "x" & character id 28}
        set tabURLs to {"", "about:blank", "data:text/plain,a, b", "https://例.test/雪?q=1&b=%2F#🎵", "u" & character id 31}
        return my framedTabs(tabTitles, tabURLs)
        """)
        let expected = [
            "\u{1C}", "A, B\u{1C}about:blank", "A, B\u{1C}data:text/plain,a, b",
            "雪 🐈‍⬛\nCafé\u{1C}https://例.test/雪?q=1&b=%2F#🎵", "x\u{1C}\u{1C}u\u{1F}",
        ].joined(separator: "\u{1F}")
        #expect(result.utf8.elementsEqual(expected.utf8))
    }

    @Test("missing or mismatched URL lists blank every URL", arguments: ["{}", "{\"u\"}", "{\"u\", \"v\", \"w\"}"])
    func mismatchedURLs(_ urls: String) throws {
        let result = try run("return my framedTabs({\"A\", \"B\"}, \(urls))")
        #expect(result == "A\u{1C}\u{1F}B\u{1C}")
    }

    @Test("successive windows start empty and preserve the caller's text delimiters")
    func successiveWindows() throws {
        let result = try run("""
        set savedDelimiters to AppleScript's text item delimiters
        set AppleScript's text item delimiters to "|"
        set firstWindow to my framedTabs({"A", "B"}, {"a", "b"})
        set emptyWindow to my framedTabs({}, {})
        set lastWindow to my framedTabs({"C"}, {"c"})
        set windowText to {firstWindow, emptyWindow, lastWindow} as text
        set AppleScript's text item delimiters to savedDelimiters
        return windowText
        """)
        #expect(result == "A\u{1C}a\u{1F}B\u{1C}b||C\u{1C}c")
    }

    @Test("thousands of tabs keep their original order and URL pairing")
    func largeWindow() throws {
        let indices = 1...4096
        let titles = indices.map { "T\($0)" }
        let urls = indices.reversed().map { "u:\($0)" }
        let result = try run("""
        set tabTitles to paragraphs of "\(titles.joined(separator: "\n"))"
        set tabURLs to paragraphs of "\(urls.joined(separator: "\n"))"
        return my framedTabs(tabTitles, tabURLs)
        """)
        let expected = zip(titles, urls).map { "\($0)\u{1C}\($1)" }.joined(separator: "\u{1F}")
        #expect(result.utf8.elementsEqual(expected.utf8))
    }
}

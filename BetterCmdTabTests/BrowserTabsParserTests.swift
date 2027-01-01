import CoreGraphics
import Testing
@testable import BetterCmdTab

@Suite("BrowserTabs parser")
struct BrowserTabsParserTests {
    @Test("parses URLs, empty URLs, duplicate titles, windows, and numeric active indices")
    func parsesBatchedWindows() {
        let first = "Window A\u{1E}2\u{1E}Same\u{1C}https://one.test/a\u{1F}Same\u{1C}"
        let second = "Window B\u{1E}1\u{1E}Other\u{1C}https://two.test/b#fragment"

        let windows = BrowserTabs.parseAllWindowTabs(first + "\u{1D}" + second)

        #expect(windows.count == 2)
        #expect(windows[0].activeIndex == 1)
        #expect(windows[0].tabs == [
            BrowserTabInfo(title: "Same", url: "https://one.test/a"),
            BrowserTabInfo(title: "Same", url: ""),
        ])
        #expect(windows[1].title == "Window B")
        #expect(windows[1].activeIndex == 0)
        #expect(windows[1].tabs[0].url == "https://two.test/b#fragment")
    }

    @Test("empty fields keep their positions but malformed tab records are skipped")
    func emptyAndMalformedTabs() {
        let records = ["", "\u{1C}url", "missing", "\u{1C}", "extra\u{1C}url\u{1C}", "title\u{1C}", ""]
        let raw = "\u{1E}9\u{1E}" + records.joined(separator: "\u{1F}") + "\u{1E}"

        #expect(BrowserTabs.parseAllWindowTabs(raw) == [
            .init(title: "", activeIndex: 2, tabs: [
                .init(title: "", url: "url"),
                .init(title: "", url: ""),
                .init(title: "title", url: ""),
            ], bounds: nil),
        ])
    }

    @Test("control separators preserve adjacent combining marks, emoji, and line breaks verbatim")
    func unicodeFields() throws {
        let title = "\u{301}Cafe\u{301}\r\n👩🏽‍💻"
        let url = "\u{FEFF}https://例.test/🇵🇱 "
        let record = "\(title)\u{1C}\(url)"
        let raw = "\u{1D}\(title)\u{1E}-1\u{1E}\(record)\u{1F}\(record)\u{1E}"

        let window = try #require(BrowserTabs.parseAllWindowTabs(raw).first)
        #expect(window.title.utf8.elementsEqual(title.utf8))
        #expect(window.activeIndex == 0)
        #expect(window.tabs.count == 2)
        for tab in window.tabs {
            #expect(tab.title.utf8.elementsEqual(title.utf8))
            #expect(tab.url.utf8.elementsEqual(url.utf8))
        }
    }

    @Test("malformed windows are skipped and an empty tab list keeps its bounds")
    func emptyAndMalformedWindows() {
        let blocks = ["incomplete\u{1E}1", "invalid\u{1E}?\u{1E}T\u{1C}u", "",
                      "Empty\u{1E}3\u{1E}\u{1E}-50 0 50 80\u{1E}ignored", ""]
        #expect(BrowserTabs.parseAllWindowTabs(blocks.joined(separator: "\u{1D}")) == [
            .init(title: "Empty", activeIndex: 0, tabs: [], bounds: CGRect(x: -50, y: 0, width: 100, height: 80)),
        ])
    }

    @Test("an empty script result or no-window marker yields no windows", arguments: ["", "NOWINDOWS"])
    func noWindows(_ raw: String) {
        #expect(BrowserTabs.parseAllWindowTabs(raw).isEmpty)
    }

    @Test("clamps the active index before converting to zero-based", arguments: [Int.min, 0, 1, 2, 99, Int.max])
    func clampsActiveIndex(_ oneBased: Int) {
        let windows = BrowserTabs.parseAllWindowTabs("Window\u{1E}\(oneBased)\u{1E}A\u{1C}u\u{1F}B\u{1C}v")
        #expect(windows.first?.activeIndex == (oneBased <= 1 ? 0 : 1))
    }

    @Test("parses the optional bounds field and tolerates a missing or malformed one")
    func parsesBounds() {
        let withBounds = "W1\u{1E}1\u{1E}A\u{1C}u\u{1E}10 20 810 620"
        let noBounds = "W2\u{1E}1\u{1E}B\u{1C}v"
        let malformed = "W3\u{1E}1\u{1E}C\u{1C}w\u{1E}10 twenty 810"

        let windows = BrowserTabs.parseAllWindowTabs(
            withBounds + "\u{1D}" + noBounds + "\u{1D}" + malformed
        )

        #expect(windows.count == 3)
        #expect(windows[0].bounds == CGRect(x: 10, y: 20, width: 800, height: 600))
        #expect(windows[1].bounds == nil)
        #expect(windows[2].bounds == nil)
    }

    @Test("rejects inverted bounds (right/bottom not past left/top)")
    func rejectsInvertedBounds() {
        let windows = BrowserTabs.parseAllWindowTabs("W\u{1E}1\u{1E}A\u{1C}u\u{1E}810 620 10 20")
        #expect(windows.first?.bounds == nil)
    }
}

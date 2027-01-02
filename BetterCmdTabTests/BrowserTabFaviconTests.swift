import Testing
@testable import BetterCmdTab

@Suite("Inline browser tab favicon requests")
struct BrowserTabFaviconTests {
    private typealias Cached = SwitcherController.CachedBrowserTabs

    private func window(active: Int = 2, limit: Int = 12) -> Cached {
        let tabs = (0..<400).map { BrowserTabInfo(title: "Tab \($0)", url: "https://example.invalid/\($0)") }
        return Cached(tabs: tabs, activeIndex: active, fetchedAt: 1,
                      faviconRange: Cached.initialFaviconRange(count: tabs.count, activeIndex: active, limit: limit))
    }

    @Test("The first request follows the displayed slice without renumbering tabs",
          arguments: [0, 2, 11, 12, 200, 399])
    func visibleSlice(active: Int) {
        var cached = window(active: active)
        let expected = SwitcherRow.visibleTabRange(count: 400, activeIndex: active, limit: 12)
        #expect(cached.faviconRange == expected)
        #expect(cached.updateFaviconRange(limit: 12) == nil)
        #expect(cached.tabs.count == 400)
        #expect(cached.tabs[active].title == "Tab \(active)")
    }

    @Test("Small windows and unlimited scans request all icons")
    func allTabs() {
        #expect(Cached.initialFaviconRange(count: 128, activeIndex: 2, limit: 12) == nil)
        #expect(Cached.initialFaviconRange(count: 129, activeIndex: 2, limit: 12) == 0..<12)
        var cached = window(limit: 0)
        #expect(cached.faviconRange == nil)
        cached.activeIndex = 398
        #expect(cached.updateFaviconRange(limit: 12) == nil)
    }

    @Test("A late focus correction and a larger limit expose new rows while the scan is fresh")
    func focusAndLimit() {
        var cached = window()
        cached.activeIndex = 399
        #expect(cached.updateFaviconRange(limit: 12)?.indices == 388..<400)
        #expect(cached.updateFaviconRange(limit: 8) == nil)
        #expect(cached.updateFaviconRange(limit: 16)?.indices == 384..<400)
        #expect(cached.updateFaviconRange(limit: 16) == nil)
        #expect(cached.fetchedAt == 1)
    }

    @Test("Switching to search or MRU can still request every cached tab")
    func expandAll() {
        var cached = window(active: 333)
        #expect(cached.updateFaviconRange(limit: 0)?.indices == cached.tabs.indices)
        #expect(cached.updateFaviconRange(limit: 0) == nil)
        #expect(cached.activeIndex == 333)
    }

    @Test("Closing a visible tab shifts new URLs into an unchanged range")
    func optimisticClose() {
        var cached = window()
        cached.removeTab(at: 4)
        #expect(cached.updateFaviconRange(limit: 12)?.last?.url == "https://example.invalid/12")
        #expect(cached.updateFaviconRange(limit: 12) == nil)
        #expect(cached.tabs.count == 399)
        #expect(cached.fetchedAt == 0)
    }
}

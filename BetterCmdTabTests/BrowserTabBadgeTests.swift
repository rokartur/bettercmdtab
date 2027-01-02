import AppKit
import Testing
@testable import BetterCmdTab

@Suite("Browser tab badges")
@MainActor
struct BrowserTabBadgeTests {
    @Test("Pages sharing a decoded favicon reuse its badge until the favicon is reloaded")
    func sharedFavicon() {
        defer { IconCache.clearBadges() }
        let browser = icon(.blue)
        let favicon = icon(.red)
        let first = IconCache.badged(favicon, browserIcon: browser)
        #expect(first !== favicon)
        #expect(first.size == NSSize(width: 64, height: 64))
        #expect(IconCache.badged(favicon, browserIcon: browser) === first)

        let reloaded = icon(.green)
        let updated = IconCache.badged(reloaded, browserIcon: browser)
        #expect(updated !== first)
        #expect(updated.tiffRepresentation != first.tiffRepresentation)
        #expect(IconCache.badged(reloaded, browserIcon: browser) === updated)
    }

    @Test("Two browser icons can badge the same favicon independently")
    func distinctBrowsers() {
        defer { IconCache.clearBadges() }
        let favicon = icon(.red)
        let blue = icon(.blue)
        let green = icon(.green)
        let first = IconCache.badged(favicon, browserIcon: blue)
        let second = IconCache.badged(favicon, browserIcon: green)
        #expect(first.tiffRepresentation != second.tiffRepresentation)
        #expect(IconCache.badged(favicon, browserIcon: blue) === first)
        #expect(IconCache.badged(favicon, browserIcon: green) === second)
    }

    @Test("Badges don't pin browser icons and clearing releases the source and composite")
    func release() {
        weak var browser: NSImage?
        weak var source: NSImage?
        weak var composite: NSImage?
        autoreleasepool {
            let app = icon(.blue)
            let favicon = icon(.red)
            browser = app
            source = favicon
            composite = IconCache.badged(favicon, browserIcon: app)
        }
        #expect(browser == nil)
        IconCache.clearBadges()
        #expect(source == nil)
        #expect(composite == nil)
    }

    private func icon(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
    }
}

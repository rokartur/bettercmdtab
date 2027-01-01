import AppKit
import Testing
@testable import BetterCmdTab

@MainActor
@Suite("Switcher app icons")
struct IconCacheTests {
    private func edge(_ layout: SwitcherLayoutMode = .list, percent: Int = 100, backing: CGFloat = 2,
                      shelf: WindowShelf = .off, dock: Bool = false, overrides: [String: ShortcutOverride] = [:]) -> Int {
        IconCache.resolveSizing(layout: layout, percent: percent, shelf: shelf, overrides: overrides,
                                dockPreviews: dock, badges: false, backingScale: backing).edge
    }

    @Test func listUsesRoundedPointSizeAtTheDisplayScale() {
        #expect(edge(backing: 1) == 27)
        #expect(edge(backing: 1.5) == 41)
        #expect(edge() == 54)
        #expect(edge(percent: 35) == 18)
        #expect(edge(percent: 150) == 82)
        #expect(edge(percent: 150, backing: 3) == 123)
    }

    @Test func invalidOrOversizedDisplaysKeepTheBoundedFullRaster() {
        #expect(edge(backing: 0) == 256)
        #expect(edge(backing: .nan) == 256)
        #expect(edge(backing: .infinity) == 256)
        #expect(edge(percent: 150, backing: 8) == 256)
    }

    @Test func sharingTheCacheWithLargerTilesKeepsFullResolution() {
        #expect(edge(.gridView) == 256)
        #expect(edge(.windowPreview) == 256)
        #expect(edge(shelf: .grid) == 256)
        #expect(edge(shelf: .previews) == 256)
        #expect(edge(dock: true) == 256)
        #expect(edge(shelf: .list) == 54)
    }

    @Test func everyListShortcutCanReuseTheLargestRaster() {
        var small = ShortcutOverride()
        small.layoutMode = .list
        small.panelScalePercent = 35
        var large = ShortcutOverride()
        large.panelScalePercent = 125
        #expect(edge(overrides: ["switchWindows": small]) == 54)
        #expect(edge(overrides: ["switchWindows": small, "scoped.7": large]) == 68)
        large.panelScalePercent = Int.max
        #expect(edge(overrides: ["scoped.7": large]) == 82)
    }

    @Test func aSingleGridOrPreviewOverrideNeedsFullResolution() {
        var option = ShortcutOverride()
        option.layoutMode = .gridView
        #expect(edge(overrides: ["switchWindows": option]) == 256)
        option.layoutMode = .windowPreview
        #expect(edge(overrides: ["scoped.7": option]) == 256)
        option.layoutMode = .list
        option.windowShelf = .grid
        #expect(edge(overrides: ["switchApps": option]) == 256)
        option.windowShelf = .previews
        #expect(edge(overrides: ["switchApps": option]) == 256)
    }

    @Test func badgesOnlyNeedTheLargerSourceForSupportedBrowsers() {
        let list = IconCache.Sizing(edge: edge(), listPoints: 27, badges: false)
        let badged = IconCache.Sizing(edge: edge(), listPoints: 27, badges: true)
        #expect(list.edge(for: "com.apple.Safari") == 54)
        #expect(badged.edge(for: "com.apple.Safari") == 256)
        #expect(badged.edge(for: "com.google.Chrome") == 256)
        #expect(badged.edge(for: "com.apple.iCal") == 54)
        #expect(badged.edge(for: nil) == 54)
    }

    @Test func launchableIconsAreReusedAtTheConfiguredSize() throws {
        let original = IconCache.sizing
        defer { IconCache.resize(to: original) }
        let row = SwitcherRow(launchable: InstalledApp(
            name: "Test", bundleID: "test.invalid.list-icons", url: Bundle.main.bundleURL
        ))
        for (points, pixels) in [(27, 54), (0, 256), (41, 82), (27, 27)] {
            IconCache.resize(to: IconCache.Sizing(edge: pixels, listPoints: CGFloat(points), badges: false))
            let image = try #require(IconCache.icon(for: row, listIconSize: CGFloat(points)))
            #expect(image.representations.first?.pixelsWide == pixels)
            #expect(image.representations.first?.pixelsHigh == pixels)
            #expect(IconCache.icon(for: row, listIconSize: 9) === image)
        }
    }

    @Test func anOlderRevealCanStillRequestALargerIcon() throws {
        let original = IconCache.sizing
        defer { IconCache.resize(to: original) }
        IconCache.resize(to: .init(edge: 54, listPoints: 27, badges: false))
        let requests: [CGFloat?] = [nil, 41]
        for (index, points) in requests.enumerated() {
            let row = SwitcherRow(launchable: InstalledApp(
                name: "Test", bundleID: "test.invalid.list-icons.\(index)", url: Bundle.main.bundleURL
            ))
            let small = try #require(IconCache.icon(for: row, listIconSize: 27))
            let large = try #require(IconCache.icon(for: row, listIconSize: points))
            #expect(small.representations.first?.pixelsWide == 54)
            #expect(large.representations.first?.pixelsWide == 256)
            #expect(IconCache.icon(for: row) === large)
        }
    }
}

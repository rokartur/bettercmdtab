import AppKit
import Testing
@testable import BetterCmdTab

@MainActor
@Suite("Switcher app icons", .serialized)
struct IconCacheTests {
    private func edge(_ layout: SwitcherLayoutMode = .list, percent: Int = 100, backing: CGFloat = 2,
                      shelf: WindowShelf = .off, dock: Bool = false, overrides: [String: ShortcutOverride] = [:]) -> Int {
        IconCache.resolveSizing(layout: layout, percent: percent, shelf: shelf, overrides: overrides,
                                dockPreviews: dock, badges: false, backingScale: backing).edge
    }

    @Test func listStaysWarmAcrossStandardDisplaysAndScalesUpForDenserOnes() {
        #expect(edge(backing: 1) == 54)
        #expect(edge(backing: 1.5) == 54)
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
        let list = IconCache.Sizing(edge: edge(), badges: false)
        let badged = IconCache.Sizing(edge: edge(), badges: true)
        #expect(!list.usesFullSizeBrowserIcon(for: "com.apple.Safari"))
        #expect(list.usesFullSizeBrowserIcon(for: "com.apple.Safari", liveBadge: true))
        #expect(!list.usesFullSizeBrowserIcon(for: "com.apple.iCal", liveBadge: true))
        #expect(badged.usesFullSizeBrowserIcon(for: "com.apple.Safari"))
        #expect(badged.usesFullSizeBrowserIcon(for: "com.google.Chrome"))
        #expect(!badged.usesFullSizeBrowserIcon(for: "com.apple.iCal"))
        #expect(!badged.usesFullSizeBrowserIcon(for: nil))
    }

    @Test func fullLayoutsAlsoIdentifyBrowserSourcesForALaterListReveal() {
        let grid = IconCache.Sizing.full
        #expect(grid.usesFullSizeBrowserIcon(for: "com.apple.Safari"))
        #expect(grid.usesFullSizeBrowserIcon(for: "com.google.Chrome"))
        #expect(!grid.usesFullSizeBrowserIcon(for: "com.apple.iCal"))
        #expect(!grid.usesFullSizeBrowserIcon(for: nil))
    }

    @Test func launchableIconsAreReusedAtTheConfiguredSize() throws {
        let original = IconCache.sizing
        defer { IconCache.resize(to: original) }
        let row = SwitcherRow(launchable: InstalledApp(
            name: "Test", bundleID: "test.invalid.list-icons", url: Bundle.main.bundleURL
        ))
        for (points, pixels) in [(27, 54), (0, 256), (41, 82), (27, 54)] {
            IconCache.resize(to: IconCache.Sizing(edge: pixels, badges: false))
            let image = try #require(IconCache.icon(for: row, listIconSize: CGFloat(points)))
            #expect(image.representations.first?.pixelsWide == pixels)
            #expect(image.representations.first?.pixelsHigh == pixels)
            #expect(IconCache.icon(for: row, listIconSize: 9) === image)
        }
    }

    @Test func aVisibleListCanMoveToADenserDisplayBeforePendingSettingsApply() {
        let list = IconCache.Sizing(edge: 54, badges: false)
        #expect(list.largerEdge(for: 27, scale: 2) == nil)
        #expect(list.largerEdge(for: 27, scale: 3) == 81)
        #expect(list.largerEdge(for: 18, scale: 3) == nil)
        #expect(list.largerEdge(for: 41, scale: 8) == 256)
        #expect(list.largerEdge(for: nil, scale: 2) == 256)
        #expect(IconCache.Sizing.full.largerEdge(for: 27, scale: 3) == nil)
    }

    @Test func olderRevealsLeaveWarmRunningAndLaunchableIconsIntact() throws {
        let original = IconCache.sizing
        defer {
            IconCache.clear()
            IconCache.resize(to: original)
        }
        let app = NSRunningApplication.current
        let running = SwitcherRow(app: app, window: nil, windowTitle: "", isMinimized: false)
        let launchable = SwitcherRow(launchable: InstalledApp(
            name: "Test", bundleID: "test.invalid.list-icons.older", url: Bundle.main.bundleURL
        ))
        IconCache.resize(to: .init(edge: 54, badges: false))
        IconCache.prewarm(pids: [app.pid])
        for row in [running, launchable] {
            let small = try #require(IconCache.icon(for: row, listIconSize: 27))
            #expect(small.representations.first?.pixelsWide == 54)
            weak var temporary: NSImage?
            try autoreleasepool {
                let large = try #require(IconCache.icon(for: row, listIconSize: 41))
                #expect(large.representations.first?.pixelsWide == 82)
                #expect(IconCache.icon(for: row, listIconSize: 41) === large)
                let grid = try #require(IconCache.icon(for: row))
                temporary = grid
                #expect(grid.representations.first?.pixelsWide == 256)
                #expect(IconCache.icon(for: row) === grid)
                #expect(IconCache.icon(for: row, listIconSize: 27) === small)
            }
            #expect(temporary == nil)
            IconCache.prewarm(pids: [app.pid])
            #expect(IconCache.icon(for: row, listIconSize: 27) === small)
        }
    }

    @Test func evictionAlsoDropsLargerIconsStillHeldByAView() throws {
        let original = IconCache.sizing
        defer {
            IconCache.clear()
            IconCache.resize(to: original)
        }
        let app = NSRunningApplication.current
        let row = SwitcherRow(app: app, window: nil, windowTitle: "", isMinimized: false)
        IconCache.resize(to: .init(edge: 54, badges: false))
        let temporary = try #require(IconCache.icon(for: row))
        let list = try #require(IconCache.icon(for: row, listIconSize: 27))
        #expect(list.representations.first?.pixelsWide == 54)
        IconCache.evict(app.pid)
        #expect(IconCache.icon(for: row) !== temporary)
        #expect(IconCache.icon(for: row, listIconSize: 27) !== list)
    }

    @Test func interruptedPrewarmCannotOverwriteAReboundRow() async throws {
        let original = IconCache.sizing
        defer {
            IconCache.clear()
            IconCache.resize(to: original)
        }
        let app = NSRunningApplication.current
        let row = SwitcherRow(app: app, window: nil, windowTitle: "", isMinimized: false)
        IconCache.resize(to: .init(edge: 54, badges: true))
        // Repeating the test host spans two warmup chunks without touching other apps.
        IconCache.prewarm(pids: Array(repeating: app.pid, count: 4))
        let old = try #require(IconCache.icon(for: row, listIconSize: 27))
        IconCache.resize(to: .init(edge: 82, badges: true))
        let resized = try #require(IconCache.icon(for: row, listIconSize: 41))
        #expect(old.representations.first?.pixelsWide == 54)
        #expect(resized.representations.first?.pixelsWide == 82)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            RunLoop.main.perform(inModes: [.common]) { continuation.resume() }
        }
        #expect(IconCache.icon(for: row, listIconSize: 41) === resized)
    }
}

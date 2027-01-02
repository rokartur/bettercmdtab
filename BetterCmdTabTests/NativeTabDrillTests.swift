import AppKit
import ApplicationServices
import Testing
@testable import BetterCmdTab

@Suite("Native tab drill")
@MainActor
struct NativeTabDrillTests {
    @Test func collapsedGroupIsReadyInTabBarOrder() {
        let front = AXUIElementCreateSystemWide()
        let sibling = AXUIElementCreateApplication(getpid())
        let tabs = [
            TabWindowRef(ref: sibling, title: "Left", cgWindowID: 2),
            TabWindowRef(ref: front, title: "Right", cgWindowID: 1),
        ]
        let window = WindowInfo(ref: front, cgWindowID: 1, title: "Right", isMinimized: false, tabWindows: tabs)
        let row = SwitcherRow.from(app: .current, window: window)
        #expect(row.hasNativeTabGroup)
        #expect(row.tabWindows.map(\.cgWindowID) == [2, 1])
        #expect(row.withWindowTitle("Renamed").hasNativeTabGroup)
    }

    @Test func inContentTabsStillNeedPrefetch() {
        let window = AXUIElementCreateSystemWide()
        let row = SwitcherRow(app: .current, window: window, windowTitle: "Editor", isMinimized: false,
                              tabs: [window, AXUIElementCreateApplication(getpid())])
        #expect(row.hasTabs)
        #expect(!row.hasNativeTabGroup)
    }

    @Test func ordinaryAndSingleWindowsStillAllowTabDiscovery() {
        let window = AXUIElementCreateSystemWide()
        let front = TabWindowRef(ref: window, title: "Front", cgWindowID: 1)
        for tabs in [[], [front]] {
            let row = SwitcherRow(app: .current, window: window, windowTitle: front.title, isMinimized: false, tabWindows: tabs)
            #expect(!row.hasNativeTabGroup)
        }
    }
}

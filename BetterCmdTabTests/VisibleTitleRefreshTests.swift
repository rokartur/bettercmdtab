import AppKit
import ApplicationServices
import Testing
@testable import BetterCmdTab

@Suite("Visible window title refresh")
struct VisibleTitleRefreshTests {
    private typealias Refresh = SwitcherController.VisibleTitleRefresh
    private let refresh = Refresh(generation: 7)
    // Distinct AX identities only. The injected readers never message a process.
    private let first = AXUIElementCreateSystemWide()
    private let second = AXUIElementCreateApplication(getpid())

    private func row(_ window: AXUIElement?, _ title: String) -> SwitcherRow {
        SwitcherRow(app: .current, window: window, windowTitle: title, isMinimized: false)
    }

    private func windows(_ rows: [SwitcherRow]) -> [AXUIElement] {
        refresh.windows(in: rows, phase: .visible, currentGeneration: 7) { force in
            #expect(force)
        }
    }

    private func patch(_ rows: [SwitcherRow], _ titles: [AXRef: String]) -> [SwitcherRow]? {
        refresh.patchedRows(rows, titles: titles, phase: .visible, currentGeneration: 7)
    }

    @Test func collapsedWindowUsesPendingTitleWhileOtherTabsKeepTheirOwn() throws {
        let tabs = row(first, "Loading").browserTabRows(tabTitles: ["Loading", "Docs"])
        let others = row(second, "Mail").browserTabRows(tabTitles: ["Mail", "Calendar"])
        let expanded = [tabs[0], others[0], tabs[1], others[1]]
        var reads: [AXUIElement] = []
        let titles = Refresh.titles(for: windows(expanded)) { window in
            reads.append(window)
            return window == first ? "Loaded" : "Active tab"
        }
        #expect(reads == [first, second])
        #expect(patch(expanded, titles) == nil)

        // With identical bounds a renamed window can lose its tab match while AX is in flight.
        let frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        #expect(SwitcherController.uniqueBoundsMatch(frame: frame, in: [frame, frame]) == nil)
        let current = [tabs[0].collapsedFromBrowserTab()] + others
        let patched = try #require(patch(current, titles))
        #expect(patched.map(\.windowTitle) == ["Loaded", "Mail", "Calendar"])
    }

    @Test func matchingTitlesKeepDistinctWindowsAndAvoidRepainting() throws {
        let rows = [row(first, "Same"), row(nil, "Windowless"), row(second, "Same")]
        let targets = windows(rows)
        #expect(targets == [first, second])
        let unchanged = Refresh.titles(for: targets) { _ in "Same" }
        #expect(patch(rows, unchanged) == nil)
        let changed = Refresh.titles(for: targets) { $0 == first ? "A" : "B" }
        let patched = try #require(patch(rows, changed))
        #expect(patched.map(\.windowTitle) == ["A", "Windowless", "B"])
    }

    @Test func timeoutIsAttemptedOnceAndRetriedNextRefresh() throws {
        let tabs = row(second, "Loading").browserTabRows(tabTitles: ["Loading", "Docs"])
        let sameWindow = row(AXUIElementCreateApplication(getpid()), "Loading")
        let ordinary = row(first, "Draft")
        let targets = windows(tabs + [ordinary, sameWindow])
        var reads: [AXUIElement] = []
        let titles = Refresh.titles(for: targets) { window in
            reads.append(window)
            return window == second ? nil : "Saved"
        }
        #expect(reads == [second, first])
        let patched = try #require(patch([sameWindow, ordinary], titles))
        #expect(patched.map(\.windowTitle) == ["Loading", "Saved"])
        let retry = Refresh.titles(for: windows([sameWindow])) { _ in "Loaded" }
        #expect(patch(patched, retry)?.first?.windowTitle == "Loaded")
    }

    @Test func hiddenOrStaleRefreshSkipsScanAndPatch() {
        let rows = [row(first, "Draft")]
        let titles = [AXRef(element: first): "Saved"]
        let invalid: [(SwitcherController.Phase, UInt64)] = [(.idle, 7), (.primed, 7), (.visible, 8)]
        for (phase, generation) in invalid {
            let targets = refresh.windows(in: rows, phase: phase, currentGeneration: generation) { _ in
                Issue.record("Unexpected browser scan")
            }
            #expect(targets.isEmpty)
            #expect(refresh.patchedRows(rows, titles: titles, phase: phase, currentGeneration: generation) == nil)
        }
    }

    @Test func forcedScanPrecedesSnapshotEvenWithoutWindows() {
        var events: [String] = []
        func snapshot() -> [SwitcherRow] {
            events.append("snapshot")
            return [row(nil, "Windowless")]
        }
        let targets = refresh.windows(in: snapshot(), phase: .visible, currentGeneration: 7) { force in
            events.append(force ? "forced scan" : "cached scan")
        }
        #expect(events == ["forced scan", "snapshot"])
        #expect(targets.isEmpty)
    }
}

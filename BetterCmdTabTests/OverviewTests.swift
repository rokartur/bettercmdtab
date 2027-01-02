import AppKit
import Testing
@testable import BetterCmdTab

@Suite struct OverviewTests {
    @Test func searchIsDisplayScopedAndDeduplicatesStickyWindows() {
        let windows = DesktopWindows(order: [5, 4, 3, 2, 1], membership: [5: [90], 4: [7, 9], 3: [9], 2: [7]])
        let matches = windows.results(space: 7, visible: [7, 9], query: "cfe") { id in
            id == 4 ? ("Café", "") : ("Editor", id == 2 ? "Notes" : "Coffee")
        }
        #expect(matches == [4, 3])
        #expect(windows.results(space: 7, visible: [7, 9], query: "  ") { _ in nil } == [4, 2])
        #expect(windows.results(space: 9, visible: [7, 9], query: "") { _ in nil } == [4, 3])
    }

    @Test func tilingRequiresKnownDesktopMembership() {
        let layout = DesktopLayout(display: 1, spaces: [.init(id: 1, isDesktop: true), .init(id: 2, isDesktop: false)], current: 0)
        #expect(layout.allowsTiling(fullscreen: false, membership: [1]))
        #expect(!layout.allowsTiling(fullscreen: true, membership: [1]))
        #expect(!layout.allowsTiling(fullscreen: false, membership: [2]))
        #expect(!layout.allowsTiling(fullscreen: false, membership: [1, 2]))
        #expect(!layout.allowsTiling(fullscreen: false, membership: []))
    }
}

@Suite @MainActor
struct OverviewCardTests {
    private let frame = CGRect(x: 6, y: 6, width: 310, height: 218)

    @Test func refreshReplacesContentAndClearsMissingPreview() throws {
        let card = OverviewCard(id: 7, actions: OverviewActions())
        let row = SwitcherRow(app: .current, window: nil, windowTitle: "Draft", isMinimized: true, cgWindowID: 7)
        let image = NSImage(size: CGSize(width: 8, height: 8))
        card.configure(frame: frame, row: row, prefix: "1, 2  ·  ", canTile: true, image: image)
        let label = try #require(card.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(label.stringValue == "1, 2  ·  " + row.appName + "  Draft")
        #expect(label.toolTip == label.stringValue)
        #expect(card.preview.image === image)
        #expect(card.preview.alphaValue == 0.5)

        let restored = SwitcherRow(app: .current, window: nil, windowTitle: "Final", isMinimized: false, cgWindowID: 7)
        let smaller = frame.insetBy(dx: 10, dy: 8)
        card.configure(frame: smaller, row: restored, prefix: "", canTile: false, image: nil)
        #expect(label.stringValue == restored.appName + "  Final")
        #expect(label.toolTip == label.stringValue)
        #expect(card.preview.image == nil)
        #expect(card.preview.alphaValue == 1)
        #expect(card.preview.frame.width == smaller.width - 20)
        #expect(!card.subviews.contains { $0 is NSStackView })
    }

    // Exercise native button dispatch without ordering a window onto the user's screen.
    private final class TestPanel: NSPanel {
        var visibleForTest = true
        override var isVisible: Bool { visibleForTest }
    }

    private func panel() -> TestPanel {
        let panel = TestPanel(contentRect: CGRect(x: 0, y: 0, width: 650, height: 240),
                              styleMask: .nonactivatingPanel, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        return panel
    }

    private func card(_ id: CGWindowID, in panel: NSPanel, actions: OverviewActions) -> OverviewCard {
        let card = OverviewCard(id: id, actions: actions)
        let row = SwitcherRow(app: .current, window: nil, windowTitle: "Draft", isMinimized: false, cgWindowID: id)
        card.configure(frame: frame.offsetBy(dx: id == 1 ? 0 : 320, dy: 0), row: row, prefix: "", canTile: true, image: nil)
        panel.contentView?.addSubview(card)
        return card
    }

    private func buttons(on card: OverviewCard) throws -> [NSButton] {
        card.window?.contentView?.layoutSubtreeIfNeeded()
        let bar = try #require(card.subviews.compactMap { $0 as? NSStackView }.first)
        return bar.arrangedSubviews.compactMap { $0 as? NSButton }
    }

    @Test func retainedButtonCannotActOnTheNextHoveredWindow() throws {
        let panel = panel()
        defer { panel.close() }
        let actions = OverviewActions()
        var closed: [CGWindowID] = []
        actions.onAction = { action, card in
            if action == .close { closed.append(card.id) }
        }
        let first = card(1, in: panel, actions: actions)
        let second = card(2, in: panel, actions: actions)
        actions.show(on: first)
        let saved = try #require(buttons(on: first).first)
        saved.performClick(nil)
        #expect(closed == [1])

        actions.show(on: second)
        actions.hide(on: first)
        let current = try #require(buttons(on: second).first)
        #expect(current !== saved)
        saved.performClick(nil)
        _ = saved.accessibilityPerformPress()
        #expect(closed == [1])
        current.performClick(nil)
        #expect(closed == [1, 2])

        actions.show(on: first)
        #expect(try buttons(on: first).first === saved)
        _ = saved.accessibilityPerformPress()
        #expect(closed == [1, 2, 1])
    }

    @Test func hiddenDetachedAndDismissedControlsCannotAct() throws {
        let panel = panel()
        defer { panel.close() }
        let actions = OverviewActions()
        var count = 0
        actions.onAction = { _, _ in count += 1 }
        let first = card(1, in: panel, actions: actions)
        actions.show(on: first)
        let close = try #require(buttons(on: first).first)
        actions.hide(on: first)
        close.performClick(nil)
        actions.show(on: first)
        first.isHidden = true
        close.performClick(nil)
        first.isHidden = false
        panel.visibleForTest = false
        close.performClick(nil)
        panel.visibleForTest = true
        first.removeFromSuperview()
        close.performClick(nil)
        #expect(count == 0)

        panel.contentView?.addSubview(first)
        close.performClick(nil)
        #expect(count == 1)
        actions.stop()
        #expect(actions.hoveredCard == nil)
        close.performClick(nil)
        #expect(count == 1)
    }

    @Test func changedEligibilityAndReplacementRowsInvalidateRetainedButtons() throws {
        let panel = panel()
        defer { panel.close() }
        let actions = OverviewActions()
        var dispatched: [OverviewAction] = []
        actions.onAction = { action, _ in dispatched.append(action) }
        let first = card(1, in: panel, actions: actions)
        actions.show(on: first)
        let full = try buttons(on: first)
        try #require(full.count == 7)
        #expect(full.allSatisfy { !($0.toolTip ?? "").isEmpty })

        let row = SwitcherRow(app: .current, window: nil, windowTitle: "Updated", isMinimized: false, cgWindowID: 1)
        first.configure(frame: frame, row: row, prefix: "", canTile: false, image: nil)
        let basic = try buttons(on: first)
        try #require(basic.count == 3)
        full[0].performClick(nil)
        full[3].performClick(nil)
        basic[0].performClick(nil)
        #expect(dispatched == [.close])

        let tab = BrowserTabRef(index: 2, parentTitle: "Draft", url: "", isActive: true)
        let replacement = SwitcherRow(app: .current, window: nil, windowTitle: "Replacement", isMinimized: false, cgWindowID: 1, browserTab: tab)
        first.configure(frame: frame, row: replacement, prefix: "", canTile: false, image: nil)
        let current = try #require(buttons(on: first).first)
        basic[0].performClick(nil)
        #expect(dispatched == [.close])
        current.performClick(nil)
        #expect(dispatched == [.close, .close])

        actions.hide(on: first)
        first.configure(frame: frame, row: replacement, prefix: "", canTile: true, image: nil)
        #expect(!first.subviews.contains { $0 is NSStackView })
        actions.show(on: first)
        let restored = try buttons(on: first)
        try #require(restored.count == 7)
        #expect(restored[0] !== full[0])
    }
}

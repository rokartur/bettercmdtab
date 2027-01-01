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

    @Test func hoverReusesControlsAndUpdatesTilingWhileVisible() throws {
        let actions = OverviewActions()
        let first = OverviewCard(id: 1, actions: actions)
        let second = OverviewCard(id: 2, actions: actions)
        for card in [first, second] {
            let row = SwitcherRow(app: .current, window: nil, windowTitle: "", isMinimized: false, cgWindowID: card.id)
            card.configure(frame: frame, row: row, prefix: "", canTile: true, image: nil)
        }
        actions.show(on: first)
        let full = try #require(first.subviews.compactMap { $0 as? NSStackView }.first)
        let close = try #require(full.arrangedSubviews.first as? NSButton)
        #expect(full.arrangedSubviews.count == 7)
        #expect(full.arrangedSubviews.allSatisfy { !($0.toolTip ?? "").isEmpty })
        #expect(actions.actionTarget(for: close, pressedOn: first) === first)
        actions.show(on: second)
        actions.hide(on: first)
        #expect(actions.hoveredCard === second)
        #expect(full.superview === second)
        #expect(actions.actionTarget(for: close, pressedOn: first) == nil)
        #expect(actions.actionTarget(for: close, pressedOn: second) === second)

        let row = SwitcherRow(app: .current, window: nil, windowTitle: "", isMinimized: false, cgWindowID: 2)
        second.configure(frame: frame, row: row, prefix: "", canTile: false, image: nil)
        let basic = try #require(second.subviews.compactMap { $0 as? NSStackView }.first)
        #expect(basic.arrangedSubviews.count == 3)
        #expect(full.superview == nil)
        #expect(actions.actionTarget(for: close, pressedOn: second) == nil)
        #expect(actions.hoveredCard === second)
        actions.hide(on: second)
        second.configure(frame: frame, row: row, prefix: "", canTile: true, image: nil)
        #expect(actions.hoveredCard == nil)
        actions.show(on: second)
        #expect(full.superview === second)
        #expect(basic.superview == nil)
    }
}

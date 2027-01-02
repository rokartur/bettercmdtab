import ApplicationServices
import CoreGraphics
import Foundation
import Testing
@testable import BetterCmdTab

@Suite("WindowEnumerator")
struct WindowEnumeratorTests {
    @Test func scanIncludesHighWaterfoxTokenAndRemainsBounded() {
        let ids = WindowEnumerator.bruteForceIDs
        #expect(ids.contains(0))
        #expect(ids.contains(1518))
        #expect(ids.contains(4095))
        #expect(!ids.contains(4096))
    }

    @Test func scanStopsWhenOnlyMemoizedGapsRemain() {
        let expected: Set<CGWindowID> = [10, 20, 30]
        #expect(WindowEnumerator.needsBruteScan(
            isRegularApp: true, expectedCGWindowIDs: expected, coveredWids: [10], knownUncoverable: [30]
        ))
        #expect(!WindowEnumerator.needsBruteScan(
            isRegularApp: true, expectedCGWindowIDs: expected, coveredWids: [10, 20], knownUncoverable: [30]
        ))
    }

    @Test func onlyQuillsNetworkingProxyIsExcluded() {
        let quill = "com.quillmeetings.Quill-desktop"
        #expect(WindowEnumerator.isQuillProxy(title: "Networking Proxy Window", bundleID: quill))
        #expect(!WindowEnumerator.isQuillProxy(title: "Networking Proxy Window", bundleID: "com.example.editor"))
        #expect(!WindowEnumerator.isQuillProxy(title: "Meeting", bundleID: quill))
    }

    @Test func onlyGrokBotsOverlayDialogIsExcluded() {
        let grok = "com.anysphere.sand"
        let dialog = kAXDialogSubrole as String
        #expect(WindowEnumerator.isGrokBotOverlay(subrole: dialog, title: "Sand", bundleID: grok))
        #expect(!WindowEnumerator.isGrokBotOverlay(subrole: dialog, title: "Sand", bundleID: "com.example.editor"))
        #expect(!WindowEnumerator.isGrokBotOverlay(subrole: dialog, title: "Grok Bot", bundleID: grok))
        #expect(!WindowEnumerator.isGrokBotOverlay(
            subrole: kAXStandardWindowSubrole as String, title: "Sand", bundleID: grok))
    }

    @Test("Document tabs preserve titles and fall back to file names only")
    func documentTabTitles() {
        let file = "file:///Users/example/My%20Design.af"
        #expect(WindowEnumerator.tabTitle("Edited", document: file, filename: nil) == "Edited")
        #expect(WindowEnumerator.tabTitle(nil, document: file, filename: nil) == "My Design.af")
        #expect(WindowEnumerator.tabTitle(" ", document: nil, filename: "/tmp/Logo.af") == "Logo.af")
        #expect(WindowEnumerator.tabTitle(nil, document: "https://example.org/private", filename: nil).isEmpty)
    }

    @Test func recoverMissingSpaceWindowOnlyWhileBothIDsAgree() {
        #expect(WindowEnumerator.canRecover(42, expected: [42], covered: [], liveID: 42))
        #expect(!WindowEnumerator.canRecover(42, expected: [], covered: [], liveID: 42))
        #expect(!WindowEnumerator.canRecover(42, expected: [42], covered: [42], liveID: 42))
        #expect(!WindowEnumerator.canRecover(42, expected: [42], covered: [], liveID: 0))
        #expect(!WindowEnumerator.canRecover(42, expected: [42], covered: [], liveID: 43))
    }

    private func collapsedWindow(_ front: CGWindowID, tabs: [CGWindowID], tokens: [CGWindowID: UInt32] = [:],
                                 bar: [String] = []) -> WindowInfo {
        let ref = AXUIElementCreateSystemWide()
        let refs = tabs.map { wid in
            TabWindowRef(ref: ref, title: String(wid), cgWindowID: wid, tokenID: tokens[wid] ?? wid)
        }
        return WindowInfo(ref: ref, cgWindowID: front, title: "", isMinimized: false,
                          tabWindows: WindowEnumerator.orderTabWindows(refs, byTitles: bar))
    }

    @Test func recoveryRestoresDiscoveryOrderBeforeReadingTheCurrentBar() {
        let window = collapsedWindow(1, tabs: [1, 7, 3], tokens: [7: 20, 3: 1518], bar: ["3", "1", "7"])
        #expect(window.tabWindows.map(\.cgWindowID) == [3, 1, 7])
        var requested: [UInt32] = []
        let recovery = WindowEnumerator.recoverableTabs(from: [window], expected: [1, 3, 7], covered: [1]) { token in
            requested.append(token)
            return (AXUIElementCreateSystemWide(), token == 20 ? 7 : 3)
        }
        #expect(requested == [20, 1518])
        #expect(recovery.tabs.map(\.cgWindowID) == [7, 3])
        #expect(!recovery.retryOnTimeout)
    }

    @Test func scansResolveIndependentHandlesForTheSameToken() throws {
        let window = collapsedWindow(1, tabs: [1, 2], tokens: [2: 1518])
        // Inert handles stand in for two scans. No AX messages are sent.
        let first = AXUIElementCreateApplication(300001)
        let second = AXUIElementCreateApplication(300002)
        for ref in [first, second] {
            let recovery = WindowEnumerator.recoverableTabs(from: [window], expected: [1, 2], covered: [1]) { token in
                #expect(token == 1518)
                return (ref, 2)
            }
            let tab = try #require(recovery.tabs.first)
            #expect(tab.ref === ref)
            #expect(tab.ref !== window.tabWindows[1].ref)
            #expect(tab.tokenID == 1518)
        }
    }

    @Test func missingTokenRequiresFreshDiscovery() {
        let window = collapsedWindow(1, tabs: [1, 2], tokens: [2: 0])
        let recovery = WindowEnumerator.recoverableTabs(from: [window], expected: [1, 2], covered: [1]) { token in
            #expect(token == 0)
            return nil
        }
        #expect(recovery.tabs.isEmpty)
        #expect(recovery.retryOnTimeout)
    }

    @Test func formerlyListedTabsNeedFreshDiscoveryOrder() {
        let ref = AXUIElementCreateSystemWide()
        let listed = TabWindowRef(ref: ref, title: "Listed", cgWindowID: 2)
        let previous = WindowInfo(ref: ref, cgWindowID: 1, title: "", isMinimized: false, tabWindows: [listed])
        let recovery = WindowEnumerator.recoverableTabs(from: [previous], expected: [1, 2], covered: [1]) { _ in
            Issue.record("An AX list does not establish token order")
            return nil
        }
        #expect(recovery.tabs.isEmpty)
        #expect(!recovery.retryOnTimeout)
    }

    @Test func recoverOnlyMissingSiblingsAcrossGroups() {
        // The front can be anywhere in tab-bar order. AX now lists tab 3,
        // and tab 4 has closed. Neither needs a live lookup.
        let previous = [collapsedWindow(1, tabs: [2, 1, 3, 4]), collapsedWindow(5, tabs: [5, 6])]
        var checked: [CGWindowID] = []
        let recovery = WindowEnumerator.recoverableTabs(
            from: previous, expected: [1, 2, 3, 5, 6], covered: [1, 3, 5]
        ) { token in
            checked.append(token)
            return (AXUIElementCreateSystemWide(), token)
        }
        #expect(checked == [2, 6])
        #expect(recovery.tabs.map(\.cgWindowID) == [2, 6])
    }

    @Test(arguments: [Set<CGWindowID>(), [1], [0], [2, 7]])
    func skipTabLookupsWhenTheyCannotReplaceTheSweep(missing: Set<CGWindowID>) {
        let previous = [collapsedWindow(1, tabs: [0, 2, 1])]
        let recovery = WindowEnumerator.recoverableTabs(from: previous, expected: missing, covered: []) { _ in
            Issue.record("Already checked fronts, invalid IDs and new windows must bypass sibling recovery")
            return nil
        }
        #expect(recovery.tabs.isEmpty)
        #expect(!recovery.retryOnTimeout)
    }

    @Test func memoizedMissCanBeRediscoveredOnTheWayToAnotherTab() {
        // A transient AX error hid tab 3 at token 20. The sweep still has to
        // pass it to reach tab 2 at token 1518, even with 3 in the memo.
        let expected: Set<CGWindowID> = [1, 2, 3]
        let known = WindowEnumerator.uncoverableWids(expectedCGWindowIDs: expected, coveredWids: [1, 2])
        #expect(WindowEnumerator.needsBruteScan(isRegularApp: true, expectedCGWindowIDs: expected,
                                               coveredWids: [1], knownUncoverable: known))
        let first = WindowEnumerator.recoverableTabs(
            from: [collapsedWindow(1, tabs: [1, 2])], expected: expected, covered: [1]
        ) { _ in
            Issue.record("An incomplete group must leave discovery and its timeout memo alone")
            return nil
        }
        #expect(first.tabs.isEmpty)
        #expect(!first.retryOnTimeout)

        let next = WindowEnumerator.recoverableTabs(
            from: [collapsedWindow(1, tabs: [1, 3, 2], tokens: [3: 20, 2: 1518])], expected: expected, covered: [1]
        ) { (AXUIElementCreateSystemWide(), $0 == 20 ? 3 : 2) }
        #expect(next.tabs.map(\.cgWindowID) == [3, 2])
    }

    @Test(arguments: [CGWindowID(0), 42])
    func failedValidationDiscardsThePrefixAndAllowsOnlyOneTimeoutRetry(liveID: CGWindowID) {
        let expected: Set<CGWindowID> = [1, 2, 3, 4]
        let first = WindowEnumerator.recoverableTabs(
            from: [collapsedWindow(1, tabs: [1, 2, 3, 4])], expected: expected, covered: [1]
        ) { token in
            #expect(token != 4)
            return (AXUIElementCreateSystemWide(), token == 2 ? 2 : liveID)
        }
        #expect(first.tabs.isEmpty)
        #expect(first.retryOnTimeout)

        // The fallback timed out after finding only tab 2. A second
        // timeout must be memoized even though this is still a tab group.
        let next = WindowEnumerator.recoverableTabs(
            from: [collapsedWindow(1, tabs: [1, 2])], expected: expected, covered: [1]
        ) { _ in
            Issue.record("No second speculative validation")
            return nil
        }
        #expect(next.tabs.isEmpty)
        #expect(!next.retryOnTimeout)
    }

    // MARK: - cgWindowBucket

    @Test("layer 0, opaque, large enough -> normal")
    func normalWindow() {
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 200, height: 200) == .normal)
    }

    @Test("Dock-level-and-above overlays -> nonNormalLayer (the notification phantom)")
    func notificationPhantom() {
        // Teams Notification Center "Window": level 20 (Dock); a second helper at 103.
        #expect(WindowEnumerator.cgWindowBucket(layer: 20, alpha: 1.0, width: 200, height: 200) == .nonNormalLayer)
        #expect(WindowEnumerator.cgWindowBucket(layer: 103, alpha: 1.0, width: 200, height: 200) == .nonNormalLayer)
    }

    @Test("floating / modal / utility windows (levels 1-19) stay switchable")
    func keepBandWindows() {
        // "Float on top" document window, modal panel, utility panel — real,
        // user-reachable windows that must NOT be dropped.
        #expect(WindowEnumerator.cgWindowBucket(layer: 3, alpha: 1.0, width: 200, height: 200) == .normal)
        #expect(WindowEnumerator.cgWindowBucket(layer: 8, alpha: 1.0, width: 200, height: 200) == .normal)
        #expect(WindowEnumerator.cgWindowBucket(layer: 19, alpha: 1.0, width: 200, height: 200) == .normal)
    }

    @Test("sub-normal desktop band -> nonNormalLayer")
    func desktopBand() {
        #expect(WindowEnumerator.cgWindowBucket(layer: -1, alpha: 1.0, width: 360, height: 360) == .nonNormalLayer)
    }

    @Test("Dock level is the drop floor; one below stays")
    func dropFloorBoundary() {
        let floor = WindowEnumerator.dockWindowLevel
        #expect(WindowEnumerator.cgWindowBucket(layer: floor, alpha: 1.0, width: 200, height: 200) == .nonNormalLayer)
        #expect(WindowEnumerator.cgWindowBucket(layer: floor - 1, alpha: 1.0, width: 200, height: 200) == .normal)
    }

    @Test("layer 0 but invisible or sub-100px -> excluded")
    func excludedWindow() {
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 0.0, width: 200, height: 200) == .excluded)
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 50, height: 50) == .excluded)
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 200, height: 50) == .excluded)
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 50, height: 200) == .excluded)
    }

    @Test("non-switchable layer takes precedence over alpha/size")
    func layerPrecedence() {
        #expect(WindowEnumerator.cgWindowBucket(layer: 20, alpha: 0.0, width: 50, height: 50) == .nonNormalLayer)
    }

    @Test("missing bounds defaults to large enough -> normal")
    func missingBoundsKept() {
        // snapshotCGWindowMap defaults an absent bounds key to greatestFiniteMagnitude
        // so a window with no bounds is kept (the prior "no bounds -> keep" behavior).
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: .greatestFiniteMagnitude, height: .greatestFiniteMagnitude) == .normal)
    }

    @Test("present-but-empty bounds (0x0) -> excluded")
    func emptyBoundsExcluded() {
        // A bounds dict missing Width/Height yields 0, which the size gate excludes.
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 0, height: 0) == .excluded)
    }

    @Test("Stage Manager: strip-tile sized windows stay normal (#116)")
    func stageManagerKeepsStripTiles() {
        // Measured on macOS 26: an off-stage window is reported at ~83×103.
        // With Stage Manager off that is a junk surface; with it on it is a real
        // user window and must stay in the CG hint / on-screen set.
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 83, height: 103) == .excluded)
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 1.0, width: 83, height: 103, stageManager: true) == .normal)
    }

    @Test("Stage Manager does not re-admit invisible or overlay windows")
    func stageManagerKeepsOtherGates() {
        #expect(WindowEnumerator.cgWindowBucket(layer: 0, alpha: 0.0, width: 83, height: 103, stageManager: true) == .excluded)
        #expect(WindowEnumerator.cgWindowBucket(layer: 20, alpha: 1.0, width: 83, height: 103, stageManager: true) == .nonNormalLayer)
    }

    // MARK: - text input indicator

    @Test("84x77 untitled AXDialog -> small untitled dialog")
    func textInputIndicatorShape() {
        #expect(WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: CGSize(width: 84, height: 77)))
    }

    @Test("titled, standard, >=100pt, zero-sided or unknown-size windows -> not a small untitled dialog")
    func keepOtherWindowShapes() {
        let small = CGSize(width: 84, height: 77)
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "Preview", size: small))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXStandardWindow", title: "", size: small))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: CGSize(width: 83, height: 103)))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: CGSize(width: 100, height: 77)))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: CGSize(width: 84, height: 100)))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: CGSize(width: 0, height: 77)))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: CGSize(width: 84, height: 0)))
        #expect(!WindowEnumerator.isSmallUntitledDialog(subrole: "AXDialog", title: "", size: nil))
    }

    @Test("not main, not modal, AXCloseButton kAXErrorNoValue -> chromeless")
    func chromelessDialog() {
        #expect(WindowEnumerator.isChromelessDialog(values: [false as NSNumber, false as NSNumber, axError(.noValue)]))
    }

    @Test("main, modal, closable or unreadable dialogs -> kept")
    func keepDialogsWithChrome() {
        #expect(!WindowEnumerator.isChromelessDialog(values: [true as NSNumber, false as NSNumber, axError(.noValue)]))
        #expect(!WindowEnumerator.isChromelessDialog(values: [false as NSNumber, true as NSNumber, axError(.noValue)]))
        #expect(!WindowEnumerator.isChromelessDialog(values: [false as NSNumber, false as NSNumber, AXUIElementCreateSystemWide()]))
        #expect(!WindowEnumerator.isChromelessDialog(values: [false as NSNumber, false as NSNumber, axError(.attributeUnsupported)]))
        #expect(!WindowEnumerator.isChromelessDialog(values: [axError(.noValue), false as NSNumber, axError(.noValue)]))
        #expect(!WindowEnumerator.isChromelessDialog(values: [false as NSNumber, false as NSNumber]))
    }

    private func axError(_ error: AXError) -> AXValue {
        var error = error
        return AXValueCreate(.axError, &error)!
    }

    // MARK: - snapshot z-order

    private func entry(wid: Int, layer: Int = 0, onscreen: Bool = true) -> NSDictionary {
        [
            kCGWindowOwnerPID as String: 1,
            kCGWindowNumber as String: wid,
            kCGWindowLayer as String: layer,
            kCGWindowBounds as String: ["Width": 800.0, "Height": 600.0],
            kCGWindowIsOnscreen as String: onscreen,
        ] as NSDictionary
    }

    @Test("z-order follows the on-screen list, not the .optionAll list")
    func zOrderFromOnscreenList() {
        // Measured on macOS 27.2: after window 1 is raised, `.optionAll` still lists
        // creation order while the on-screen list has 1 in front.
        let all = [entry(wid: 4, onscreen: false), entry(wid: 3), entry(wid: 2), entry(wid: 1), entry(wid: 9, layer: 25)]
        let onscreen = [entry(wid: 9, layer: 25), entry(wid: 1), entry(wid: 3), entry(wid: 2)]
        let snapshot = WindowEnumerator.snapshot(all: all, onscreenFrontToBack: onscreen, stageManager: false)
        #expect(snapshot.zOrder(for: 1) == [1, 3, 2])
        #expect(snapshot.ids(for: 1) == [1, 2, 3, 4])
    }
}

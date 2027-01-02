import AppKit
import Testing
@testable import BetterCmdTab

@Suite("RowLabels")
struct RowLabelsTests {

    @Test("disabled hints skip running app metadata lookups")
    func disabledSkipsAppLookups() {
        final class App: NSRunningApplication, @unchecked Sendable {
            override var localizedName: String? {
                Issue.record("Read the app name with hints disabled")
                return nil
            }
            override var bundleIdentifier: String? {
                Issue.record("Read the bundle identifier with hints disabled")
                return nil
            }
        }
        let row = SwitcherRow(app: App(), window: nil, windowTitle: "Docs", isMinimized: false)
        #expect(RowLabels.labels(for: [row], enabled: false) == [""])
    }

    @Test("home-row pool gives each window its own single letter in panel order")
    func homeRowSingleLetters() {
        let rows = [
            RowLabels.Input(appName: "Arc", windowTitle: "GitHub"),
            RowLabels.Input(appName: "Arc", windowTitle: "Docs"),
            RowLabels.Input(appName: "Xcode", windowTitle: "Project"),
        ]
        let labels = RowLabels.labels(forInputs: rows, homeRowLetters: Array("asdfjkl"))
        #expect(labels == ["a", "s", "d"])
    }

    @Test("home-row pool skips reserved letters and custom app letters")
    func homeRowSkipsReservedAndCustom() {
        let rows = [
            RowLabels.Input(appName: "Arc", windowTitle: "", bundleID: "company.thebrowser.Browser"),
            RowLabels.Input(appName: "Notes", windowTitle: ""),
            RowLabels.Input(appName: "Mail", windowTitle: ""),
        ]
        // "f" is reserved by default for full screen.
        let labels = RowLabels.labels(
            forInputs: rows,
            customMappings: ["company.thebrowser.Browser": "s"],
            homeRowLetters: Array("fsad")
        )
        #expect(labels == ["s", "a", "d"])
    }

    @Test("rows past the end of the home-row pool get no hint")
    func homeRowPoolExhausted() {
        let rows = (0..<3).map { RowLabels.Input(appName: "App", windowTitle: "\($0)") }
        let labels = RowLabels.labels(forInputs: rows, homeRowLetters: Array("as"))
        #expect(labels == ["a", "s", ""])
    }

    @Test("without a home-row pool, windows of one app keep two-letter hints")
    func appNameHintsUnchanged() {
        let rows = [
            RowLabels.Input(appName: "Arc", windowTitle: "GitHub"),
            RowLabels.Input(appName: "Arc", windowTitle: "Docs"),
        ]
        #expect(RowLabels.labels(forInputs: rows) == ["ag", "ad"])
    }

    @Test("each duplicate group uses available suffixes in panel order")
    func duplicateSuffixes() {
        let arc = RowLabels.Input(appName: "Arc", windowTitle: "Docs", bundleID: "arc")
        let notes = RowLabels.Input(appName: "Notes", windowTitle: "Plan")
        let handoff = RowLabels.Input(appName: "Arc", windowTitle: "Docs", bundleID: "arc", takesLetter: false)
        let excluded = RowLabels.Input(appName: "Mail", windowTitle: "Inbox", bundleID: "mail")
        let labels = RowLabels.labels(
            forInputs: [handoff, arc, arc, notes, excluded, arc, notes, arc, arc],
            customMappings: ["arc": "b"],
            excludedBundleIDs: ["mail"],
            offHandLetters: ["c"]
        )
        // The custom jump takes b, the other hand takes c, and full screen takes f.
        #expect(labels == ["", "b", "ada", "npa", "", "add", "npd", "ade", "adg"])
    }

    @Test("a shorter hint skips a singleton and a duplicate group that ran out of suffixes")
    func exhaustedDuplicateSuffixes() {
        let a = RowLabels.Input(appName: "A", windowTitle: "")
        let ab = RowLabels.Input(appName: "A", windowTitle: "B")
        let ac = RowLabels.Input(appName: "A", windowTitle: "C")
        let labels = RowLabels.labels(
            forInputs: [a, a, a, ab, ab, ab, ab, ab, ac],
            offHandLetters: Set(RowLabels.suffixAlphabet).subtracting("abcd")
        )
        #expect(labels == ["aa", "ad", "a", "aba", "abb", "abc", "abd", "ab", "ac"])
    }

    @Test("a shorter hint can reuse a longer base only after all its rows move")
    func overlappingDuplicateGroups() {
        let a = RowLabels.Input(appName: "A", windowTitle: "")
        let ab = RowLabels.Input(appName: "A", windowTitle: "B")
        let labels = RowLabels.labels(forInputs: [a, a, ab, ab])
        // Dictionary order determines whether the ab group has already freed its base.
        #expect(labels == ["aa", "ab", "aba", "abb"] || labels == ["aa", "ac", "aba", "abb"])
    }
}

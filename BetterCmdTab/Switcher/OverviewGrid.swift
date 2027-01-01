import AppKit
import BetterShortcuts

extension DesktopLayout {
    func allowsTiling(fullscreen: Bool, membership: Set<UInt64>) -> Bool {
        guard !fullscreen else { return false }
        let targets = spaces.filter { membership.contains($0.id) }
        return !targets.isEmpty && targets.allSatisfy(\.isDesktop)
    }
}

extension DesktopWindows {
    /// Iterate the front-to-back inventory once so sticky windows occur once in search.
    func results(space: UInt64, visible: Set<UInt64>, query: String, labels: (CGWindowID) -> (String, String)?) -> [CGWindowID] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return windows(on: space) }
        return order.filter { id in
            guard let spaces = membership[id], !visible.isDisjoint(with: spaces),
                  let (app, title) = labels(id) else { return false }
            return FuzzyMatch.matches(query: term, appName: app, windowTitle: title)
        }
    }
}

@MainActor
final class OverviewGrid: NSObject, NSSearchFieldDelegate {
    private unowned let panel: SpacePanel
    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let grid = NSView()
    private let actions = OverviewActions()
    private var cards: [OverviewCard] = []
    private var cardsByID: [CGWindowID: OverviewCard] = [:]
    private var selected = 0
    private var stripFocused = false
    private var timer: Timer?
    private var columns = 1
    private var target: SwitcherRow? {
        guard !stripFocused, cards.indices.contains(selected) else { return nil }
        return panel.rows[cards[selected].id]
    }

    init(panel: SpacePanel, size: CGSize, top: CGFloat) {
        self.panel = panel
        super.init()
        search.frame = CGRect(x: size.width / 4, y: size.height - top + 8, width: size.width / 2, height: 28)
        search.placeholderString = String(localized: "Search")
        search.delegate = self
        panel.canvas.addSubview(search)
        scroll.frame = CGRect(x: 24, y: 16, width: size.width - 48, height: max(1, panel.strip.frame.minY - 32))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = grid
        panel.canvas.addSubview(scroll)
    }

    func start() {
        panel.makeFirstResponder(search)
        inventory = currentInventory()
        // Observe the existing AX cache only while visible. Don't enumerate
        // windows or repeat captures on every tick.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkInventory() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private struct Entry: Equatable {
        let minimized: Bool
        let hidden: Bool
        let title: String
    }

    private var inventory: [CGWindowID: Entry] = [:]
    private func checkInventory() {
        guard !panel.loading else { return }
        let snapshot = currentInventory()
        guard snapshot != inventory else { return }
        inventory = snapshot
        panel.reload()
    }

    private func currentInventory() -> [CGWindowID: Entry] {
        var snapshot: [CGWindowID: Entry] = [:]
        for app in panel.catalog.entries.values where !app.app.isTerminated {
            let hidden = app.app.isHidden
            for window in app.windows {
                snapshot[window.cgWindowID] = Entry(minimized: window.isMinimized, hidden: hidden, title: window.title)
            }
        }
        return snapshot
    }

    func controlTextDidChange(_ obj: Notification) {
        stripFocused = false
        selected = 0
        update(preserve: false)
    }

    func selectSpace(_ index: Int) {
        search.stringValue = ""
        stripFocused = true
        selected = 0
        panel.move(by: index - panel.selected)
        panel.makeFirstResponder(search)
    }

    func update(preserve: Bool = true) {
        let old = preserve ? target?.cgWindowID : nil
        let spaces = panel.layout.spaces
        let query = search.stringValue
        let ids = panel.windows.results(space: spaces[panel.selected].id, visible: Set(spaces.map(\.id)), query: query) { id in
            panel.rows[id].map { ($0.appName, $0.windowTitle) }
        }
        let rows = ids.compactMap { panel.rows[$0] }
        selected = old.flatMap { id in rows.firstIndex { $0.cgWindowID == id } } ?? min(selected, max(0, rows.count - 1))
        let viewport = scroll.contentSize
        columns = max(1, Int(viewport.width / 290))
        let cell = CGSize(width: viewport.width / CGFloat(columns), height: min(230, max(140, viewport.height)))
        let lines = (rows.count + columns - 1) / columns
        let size = CGSize(width: viewport.width, height: max(viewport.height, CGFloat(lines) * cell.height))
        if grid.frame.size != size { grid.frame.size = size }

        // A narrower search can be undone on the next keystroke. Reuse its cards
        // only for windows that are still in this panel's inventory.
        for id in cardsByID.keys where panel.rows[id] == nil { cardsByID[id] = nil }
        let next = rows.enumerated().map { index, row in
            let id = row.cgWindowID
            let frame = CGRect(x: CGFloat(index % columns) * cell.width,
                               y: size.height - CGFloat(index / columns + 1) * cell.height, width: cell.width, height: cell.height)
            var prefix = ""
            if !query.isEmpty {
                let numbers = spaces.indices.filter { panel.windows.membership[id]?.contains(spaces[$0].id) == true }
                prefix = numbers.map { String($0 + 1) }.joined(separator: ", ") + "  ·  "
            }
            let card = self.card(for: id)
            card.configure(frame: frame.insetBy(dx: 6, dy: 6), row: row, prefix: prefix, canTile: canTile(row),
                           image: panel.previews ? WindowThumbnailCache.shared.image(for: id) : nil)
            return card
        }
        if !cards.elementsEqual(next, by: ===) {
            grid.subviews = next
            for card in cards where card.superview == nil {
                actions.hide(on: card)
                if card.preview.image != nil { card.preview.image = nil }
            }
            cards = next
        }
        highlight()
    }

    private func card(for id: CGWindowID) -> OverviewCard {
        if let card = cardsByID[id] { return card }
        let card = OverviewCard(id: id, actions: actions)
        card.overview = self
        cardsByID[id] = card
        return card
    }

    fileprivate func performAction(_ action: OverviewAction, on card: OverviewCard) {
        // A refresh can move or remove the card while AppKit is tracking a click.
        guard let index = cards.firstIndex(where: { $0 === card }) else { return }
        stripFocused = false
        selected = index
        highlight()
        performAction(action)
    }

    func refreshImages() {
        guard panel.previews else { return }
        for card in cards where card.preview.image == nil {
            card.preview.image = WindowThumbnailCache.shared.image(for: card.id)
        }
    }

    private func highlight() {
        for (i, card) in cards.enumerated() {
            card.layer?.borderWidth = !stripFocused && selected == i ? 3 : 0
        }
        if cards.indices.contains(selected) { grid.scrollToVisible(cards[selected].frame) }
    }

    private func canTile(_ row: SwitcherRow) -> Bool {
        panel.layout.allowsTiling(fullscreen: row.isFullscreen, membership: panel.windows.membership[row.cgWindowID] ?? [])
    }

    func arrange(_ arrangement: WindowArrangement) {
        guard let row = target, canTile(row), let window = row.window else { return }
        Activator.arrange(window: window, arrangement)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.panel.reload() }
    }

    private func performAction(_ action: OverviewAction) {
        guard let row = target else { return }
        switch action {
        case .focus:
            panel.finish()
            Activator.activate(row, instantSpace: Preferences.shared.instantSpaceSwitch) {}
        case .close: Activator.closeWindow(row)
        case .minimize: Activator.minimizeWindow(row)
        case .quit: _ = Activator.quitApp(row, force: false)
        case .left: arrange(.tileLeftHalf)
        case .right: arrange(.tileRightHalf)
        case .top: arrange(.tileTopHalf)
        case .bottom: arrange(.tileBottomHalf)
        }
    }

    func handle(_ event: NSEvent) -> Bool {
        let key = SwitchTarget.switchApps.storageKey
        let bindings: [(BetterShortcuts.Name, OverviewAction)] = [
            (.panelClose(for: key), .close), (.panelMinimize(for: key), .minimize), (.panelQuit(for: key), .quit)
        ]
        for (name, action) in bindings {
            if let shortcut = BetterShortcuts.getShortcut(for: name), shortcut.carbonKeyCode == Int(event.keyCode),
               event.modifierFlags.intersection([.command, .option, .control, .shift]) == shortcut.modifiers {
                if !event.isARepeat { performAction(action) }
                return true
            }
        }
        switch event.keyCode {
        case 53: panel.finish()
        case 36, 76:
            if stripFocused || (cards.isEmpty && search.stringValue.isEmpty) { panel.commit() }
            else { performAction(.focus) }
        case 48:
            if search.stringValue.isEmpty {
                selectSpace(panel.layout.step(panel.selected, by: event.modifierFlags.contains(.shift) ? -1 : 1))
            } else {
                step(event.modifierFlags.contains(.shift) ? -1 : 1)
            }
        case 123, 124:
            let delta = event.keyCode == 123 ? -1 : 1
            if stripFocused || cards.isEmpty && search.stringValue.isEmpty {
                selectSpace(panel.layout.step(panel.selected, by: delta))
            } else { step(delta) }
        case 126:
            if selected < columns && search.stringValue.isEmpty { selectSpace(panel.selected) }
            else { step(-columns) }
        case 125: step(stripFocused ? 0 : columns)
        default:
            guard search.stringValue.isEmpty, let number = Int(event.charactersIgnoringModifiers ?? ""),
                  (1...9).contains(number), number <= panel.layout.spaces.count else { return false }
            panel.selected = number - 1
            panel.commit()
        }
        return true
    }

    private func step(_ delta: Int) {
        guard !cards.isEmpty else { return }
        stripFocused = false
        selected = min(cards.count - 1, max(0, selected + delta))
        highlight()
    }
}

private enum OverviewAction: Int {
    case focus, close, minimize, quit, left, right, top, bottom
}

final class OverviewCard: NSView {
    let id: CGWindowID
    let preview = NSImageView()
    fileprivate weak var overview: OverviewGrid?
    private let icon = NSImageView(frame: CGRect(x: 10, y: 8, width: 26, height: 26))
    private let label = NSTextField(labelWithString: "")
    private(set) var canTile = false
    private let actions: OverviewActions

    init(id: CGWindowID, actions: OverviewActions) {
        self.id = id
        self.actions = actions
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        preview.imageScaling = .scaleProportionallyUpOrDown
        addSubview(preview)
        addSubview(icon)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    func configure(frame: CGRect, row: SwitcherRow, prefix: String, canTile: Bool, image: NSImage?) {
        let resized = self.frame.size != frame.size
        if self.frame != frame { self.frame = frame }
        if resized {
            preview.frame = CGRect(x: 10, y: 42, width: frame.width - 20, height: frame.height - 52)
            label.frame = CGRect(x: 42, y: 11, width: frame.width - 54, height: 20)
        }
        let title = prefix + row.appName + "  " + row.windowTitle
        if label.stringValue != title {
            label.stringValue = title
            label.toolTip = title
        }
        let appIcon = row.icon
        if icon.image !== appIcon { icon.image = appIcon }
        if preview.image !== image { preview.image = image }
        let alpha: CGFloat = row.isMinimized ? 0.5 : 1
        if preview.alphaValue != alpha { preview.alphaValue = alpha }
        if resized || self.canTile != canTile {
            self.canTile = canTile
            if actions.hoveredCard === self { actions.show(on: self) }
        }
    }

    override func mouseEntered(with event: NSEvent) { actions.show(on: self) }
    override func mouseExited(with event: NSEvent) { actions.hide(on: self) }
    override func mouseDown(with event: NSEvent) { overview?.performAction(.focus, on: self) }
}

/// Only one card can be hovered. Build each set of controls on demand and move it
/// between cards so crossing a grid doesn't pay for seven new buttons per window.
@MainActor
final class OverviewActions: NSObject {
    private lazy var standard = makeBar(canTile: false)
    private lazy var tiling = makeBar(canTile: true)
    private var current: NSStackView?

    var hoveredCard: OverviewCard? {
        guard let current, !current.isHidden else { return nil }
        return current.superview as? OverviewCard
    }

    func show(on card: OverviewCard) {
        let (actions, idealWidth) = card.canTile ? tiling : standard
        let width = min(card.bounds.width - 16, idealWidth)
        actions.frame = CGRect(x: (card.bounds.width - width) / 2, y: card.bounds.height - 36, width: width, height: 28)
        if actions.superview !== card {
            current?.removeFromSuperview()
            card.addSubview(actions)
        }
        actions.isHidden = false
        current = actions
    }

    func hide(on card: OverviewCard) {
        if hoveredCard === card { current?.isHidden = true }
    }

    private func makeBar(canTile: Bool) -> (NSStackView, CGFloat) {
        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.spacing = 2
        let buttons: [(OverviewAction, String, BetterShortcuts.Name)] = [
            (.close, "xmark", .panelClose), (.minimize, "minus", .panelMinimize), (.quit, "power", .panelQuit),
            (.left, "arrow.left", .windowTileLeft), (.right, "arrow.right", .windowTileRight),
            (.top, "arrow.up", .windowTileTop), (.bottom, "arrow.down", .windowTileBottom)
        ]
        for (action, symbol, name) in buttons where canTile || action.rawValue < OverviewAction.left.rawValue {
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name.displayName) else { continue }
            // The image convenience initializer measures a normal-size button
            // before the stack measures it again at the actual control size.
            let button = NSButton(frame: .zero)
            button.cell = OverviewButtonCell()
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.image = image
            button.target = self
            button.action = #selector(pressed(_:))
            button.toolTip = name.displayName
            button.tag = action.rawValue
            button.bezelStyle = .rounded
            button.controlSize = .small
            actions.addArrangedSubview(button)
        }
        return (actions, actions.fittingSize.width)
    }

    func actionTarget(for button: NSButton, pressedOn source: OverviewCard?) -> OverviewCard? {
        guard let card = hoveredCard, button.isDescendant(of: card), source == nil || source === card else { return nil }
        return card
    }

    @objc private func pressed(_ sender: NSButton) {
        let source = (sender.cell as? OverviewButtonCell)?.pressedCard
        guard let card = actionTarget(for: sender, pressedOn: source), let action = OverviewAction(rawValue: sender.tag) else { return }
        card.overview?.performAction(action, on: card)
    }
}

/// AppKit can run a refresh during a press. If the bar moves between down
/// and up, don't dispatch the release to a different window.
private final class OverviewButtonCell: NSButtonCell {
    private(set) var pressedCard: OverviewCard?

    override func trackMouse(with event: NSEvent, in cellFrame: NSRect, of controlView: NSView, untilMouseUp flag: Bool) -> Bool {
        pressedCard = (target as? OverviewActions)?.hoveredCard
        defer { pressedCard = nil }
        return super.trackMouse(with: event, in: cellFrame, of: controlView, untilMouseUp: flag)
    }
}

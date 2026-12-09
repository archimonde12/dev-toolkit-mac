import AppKit
import Carbon.HIToolbox

/// Borderless, non-activating panel: takes keyboard focus without activating
/// the app, so the app you were typing in stays frontmost for the paste.
final class BezelPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        onKeyDown?(event) // all keys handled here: no system beep
    }
}

/// The Jumpcut-style "bezel": hold the hotkey modifiers, tap V to walk down the stack, release to paste.
final class BezelController: NSObject, NSWindowDelegate {
    private enum Mode {
        case held    // hotkey modifiers still held: releasing them commits
        case sticky  // modifiers already released: wait for ↩ / ⎋ / click
    }

    private let holdModifiers: NSEvent.ModifierFlags
    private let holdSymbol: String
    private let store: ClipStore
    /// Receives the exact text that was on screen (the stack may shift while the bezel is open).
    private let onCommit: (String) -> Void
    /// Asked on each render: true when choosing a clip will also paste it.
    var willAutoPaste: () -> Bool = { false }

    private let panel: BezelPanel
    private let counterLabel = NSTextField(labelWithString: "")
    private let textLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")

    private var index = 0
    private var shownText: String?
    private var mode: Mode = .held
    private var modifierTimer: Timer?
    private(set) var isVisible = false

    init(store: ClipStore,
         holdModifiers: NSEvent.ModifierFlags,
         holdSymbol: String,
         onCommit: @escaping (String) -> Void) {
        self.store = store
        self.holdModifiers = holdModifiers
        self.holdSymbol = holdSymbol
        self.onCommit = onCommit
        self.panel = BezelPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 250),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered,
                                defer: true)
        super.init()
        configurePanel()
    }

    // MARK: Public

    /// Called by the global hotkey.
    func trigger() {
        if isVisible {
            step(+1)
            return
        }
        guard !store.isEmpty else {
            NSSound.beep()
            return
        }
        index = 0
        mode = NSEvent.modifierFlags.isSuperset(of: holdModifiers) ? .held : .sticky
        show()
    }

    func cancel() {
        hide()
    }

    // MARK: Panel

    private func configurePanel() {
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.worksWhenModal = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onKeyDown = { [weak self] event in self?.handleKey(event) }

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        counterLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        counterLabel.textColor = .secondaryLabelColor

        textLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textLabel.textColor = .labelColor
        textLabel.maximumNumberOfLines = 9
        textLabel.lineBreakMode = .byTruncatingTail
        textLabel.cell?.truncatesLastVisibleLine = true
        textLabel.isSelectable = false

        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = .tertiaryLabelColor
        hintLabel.isSelectable = false

        for view in [counterLabel, textLabel, hintLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(view)
        }
        NSLayoutConstraint.activate([
            counterLabel.topAnchor.constraint(equalTo: effect.topAnchor, constant: 14),
            counterLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 18),
            counterLabel.trailingAnchor.constraint(lessThanOrEqualTo: effect.trailingAnchor, constant: -18),

            textLabel.topAnchor.constraint(equalTo: counterLabel.bottomAnchor, constant: 10),
            textLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 18),
            textLabel.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -18),
            textLabel.bottomAnchor.constraint(lessThanOrEqualTo: hintLabel.topAnchor, constant: -10),

            hintLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 18),
            hintLabel.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -18),
            hintLabel.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -12),
        ])

        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        effect.addGestureRecognizer(click)
    }

    private func show() {
        render()
        positionOnActiveScreen()
        panel.makeKeyAndOrderFront(nil)
        isVisible = true
        if mode == .held { startModifierWatch() }
    }

    private func hide() {
        stopModifierWatch()
        shownText = nil
        guard isVisible else { return }
        isVisible = false
        panel.orderOut(nil)
    }

    private func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.midY - size.height / 2 + visible.height * 0.12)
        panel.setFrameOrigin(origin)
    }

    private func render() {
        guard let text = store.item(at: index) else { return }
        shownText = text
        counterLabel.stringValue = L("\(index + 1) / \(store.count)   ·   \(text.count) \(text.count == 1 ? "character" : "characters")", "\(index + 1) / \(store.count)   ·   \(text.count) ký tự")
        textLabel.stringValue = ClipFormat.preview(text)

        let action = willAutoPaste() ? L("paste", "dán") : L("copy (then ⌘V to paste)", "chép (rồi ⌘V để dán)")
        switch mode {
        case .held:
            hintLabel.stringValue = L("Hold \(holdSymbol) and press V to go back · ↑ forward · release to \(action) · ⎋ cancel", "Giữ \(holdSymbol) + nhấn V để lùi · ↑ quay lại · thả phím để \(action) · ⎋ huỷ")
        case .sticky:
            hintLabel.stringValue = L("V/↓ next · ↑ back · 1–9 quick pick · ↩ \(action) · ⌫ delete item · ⎋ cancel", "V/↓ tiếp · ↑ lùi · 1–9 chọn nhanh · ↩ \(action) · ⌫ xoá mục · ⎋ huỷ")
        }
    }

    // MARK: Input

    private func handleKey(_ event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        switch Int(event.keyCode) {
        case kVK_ANSI_V, kVK_DownArrow, kVK_RightArrow:
            step(+1) // V may arrive with ⇧ held (⌘⇧V hotkey): always "older"
        case kVK_Tab:
            step(shift ? -1 : +1)
        case kVK_UpArrow, kVK_LeftArrow:
            step(-1)
        case kVK_Home:
            index = 0
            render()
        case kVK_End:
            index = max(store.count - 1, 0)
            render()
        case kVK_Return, kVK_ANSI_KeypadEnter:
            commit()
        case kVK_Escape:
            cancel()
        case kVK_Delete, kVK_ForwardDelete:
            deleteCurrent()
        default:
            if let chars = event.charactersIgnoringModifiers,
               let number = Int(chars), (1...9).contains(number), number <= store.count {
                index = number - 1
                render()
            }
        }
    }

    @objc private func clicked() {
        commit()
    }

    private func step(_ delta: Int) {
        guard store.count > 0 else { return }
        // Like Jumpcut (wraparound off): stop at the newest / oldest clip.
        index = min(max(index + delta, 0), store.count - 1)
        render()
    }

    private func deleteCurrent() {
        if let shownText, let position = store.items.firstIndex(of: shownText) {
            store.remove(at: position)
        }
        if store.isEmpty {
            hide()
            return
        }
        index = min(index, store.count - 1)
        render()
    }

    private func commit() {
        guard isVisible, let chosen = shownText else { return }
        hide()
        onCommit(chosen)
    }

    // MARK: Modifier release (polling the global modifier state needs no permission)

    private func startModifierWatch() {
        stopModifierWatch()
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            guard let self, self.isVisible, self.mode == .held else { return }
            if !NSEvent.modifierFlags.isSuperset(of: self.holdModifiers) {
                self.commit()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        modifierTimer = timer
    }

    private func stopModifierWatch() {
        modifierTimer?.invalidate()
        modifierTimer = nil
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        // Clicked elsewhere / switched app: cancel without pasting.
        if isVisible { cancel() }
    }
}

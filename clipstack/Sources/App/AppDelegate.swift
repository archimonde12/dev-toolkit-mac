import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Global hotkey — same as Jumpcut on this Mac: ⌘⇧V.
/// To change: keyCode (kVK_*), carbonModifiers (cmdKey/shiftKey/optionKey/controlKey),
/// and the matching holdModifiers / symbols below.
private enum Shortcut {
    static let keyCode = UInt32(kVK_ANSI_V)
    static let carbonModifiers = UInt32(cmdKey | shiftKey)
    static let holdModifiers: NSEvent.ModifierFlags = [.command, .shift]
    static let holdSymbol = "⌘⇧"
    static let label = "⌘⇧V"
}

/// Translate shortcut: press ⌃⇧T twice quickly (DeepL-style double press).
/// Not ⌘⇧T: a global hotkey swallows the key in every app, and ⌘⇧T is “reopen closed tab” in browsers.
/// Not ⌃⌥T: Dev Tools uses it.
private enum TranslateShortcut {
    static let keyCode = UInt32(kVK_ANSI_T)
    static let carbonModifiers = UInt32(controlKey | shiftKey)
    static let doublePressWindow: TimeInterval = 0.5
    static let label = "⌃⇧T T"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = ClipStore()
    private let watcher = PasteboardWatcher()
    private var statusItem: NSStatusItem!
    private var bezel: BezelController!
    private var hotKey: HotKey?
    private var translateHotKey: HotKey?
    private var lastTranslatePress: Date?
    private var isTranslating = false
    private lazy var grabber = SelectionGrabber(watcher: watcher)
    private let appleTranslator = AppleTranslator()
    private let haikuClient = HaikuClient()
    private let translatePanel = TranslatePanel()

    // Only these switches are persisted (UserDefaults inside the sandbox container).
    // Clipboard contents are never written to disk.
    private enum Pref {
        static let autoPaste = "autoPaste"
        static let clearOnLock = "clearOnLock"
        static let translateEngine = "translateEngine"
    }
    private let defaults = UserDefaults.standard

    private var autoPaste: Bool {
        get { defaults.bool(forKey: Pref.autoPaste) }
        set { defaults.set(newValue, forKey: Pref.autoPaste) }
    }
    private var clearOnLock: Bool {
        get { defaults.bool(forKey: Pref.clearOnLock) }
        set { defaults.set(newValue, forKey: Pref.clearOnLock) }
    }
    private var canAutoPaste: Bool { autoPaste && Paster.hasPermission }
    private var engine: TranslateEngine {
        get { TranslateEngine(rawValue: defaults.string(forKey: Pref.translateEngine) ?? "") ?? .apple }
        set { defaults.set(newValue.rawValue, forKey: Pref.translateEngine) }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [Pref.autoPaste: true, Pref.clearOnLock: true,
                                     Pref.translateEngine: TranslateEngine.apple.rawValue])
        installEditMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "ClipStack")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "ClipStack — \(Shortcut.label)"
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        bezel = BezelController(store: store,
                                holdModifiers: Shortcut.holdModifiers,
                                holdSymbol: Shortcut.holdSymbol) { [weak self] text in
            self?.choose(text)
        }
        bezel.willAutoPaste = { [weak self] in self?.canAutoPaste ?? false }

        watcher.onText = { [weak self] text in self?.store.push(text) }
        watcher.start()

        hotKey = HotKey(id: 1,
                        keyCode: Shortcut.keyCode,
                        modifiers: Shortcut.carbonModifiers) { [weak self] in
            self?.bezel.trigger()
        }
        translateHotKey = HotKey(id: 2,
                                 keyCode: TranslateShortcut.keyCode,
                                 modifiers: TranslateShortcut.carbonModifiers) { [weak self] in
            self?.translatePressed()
        }
        translatePanel.onCopy = { [weak self] translation in
            self?.store.push(translation)
            self?.watcher.write(translation)
        }

        observeLockAndSleep()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.clear()
    }

    // MARK: Choosing a clip

    /// Chooses by content, not index: the stack can shift while the menu/bezel is open.
    private func choose(_ text: String) {
        store.push(text) // moves it to the top
        watcher.write(text)
        guard canAutoPaste else { return }
        // Let the bezel/menu close and focus return to the previous app first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            Paster.sendCommandV()
        }
    }

    // MARK: Translate (⌃⇧T T)

    private func translatePressed() {
        let now = Date()
        if let last = lastTranslatePress, now.timeIntervalSince(last) < TranslateShortcut.doublePressWindow {
            lastTranslatePress = nil
            Task { await translateSelection() }
        } else {
            lastTranslatePress = now
        }
    }

    private func translateSelection() async {
        guard !isTranslating else { return }
        isTranslating = true
        defer { isTranslating = false }

        let engine = self.engine
        let source: String
        do {
            source = try await grabber.grab()
        } catch {
            translatePanel.showError((error as? TranslateError)?.message ?? "\(error)", engine: engine)
            return
        }
        translatePanel.showLoading(source: source, engine: engine)
        do {
            let translation: String
            switch engine {
            case .apple:
                translation = try await appleTranslator.translate(source)
            case .haiku:
                guard let key = KeyStore.read() else {
                    throw TranslateError(message: "Chưa có API key: menu ClipStack › Nhập API key Claude…")
                }
                translation = try await haikuClient.translate(source, apiKey: key)
            }
            translatePanel.showResult(translation)
        } catch {
            translatePanel.showError((error as? TranslateError)?.message ?? "\(error)", source: source, engine: engine)
        }
    }

    @objc private func useApple() { engine = .apple }
    @objc private func useHaiku() {
        engine = .haiku
        if !KeyStore.hasKey() { enterAPIKey() }
    }

    @objc private func enterAPIKey() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "API key Claude (Anthropic)"
        alert.informativeText = "Dán API key (sk-ant-…). Key được cất trong Keychain của macOS. Chỉ dùng khi chọn dịch bằng Claude Haiku: khi đó text bạn bôi đen được gửi lên Anthropic."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "sk-ant-..."
        alert.accessoryView = field
        alert.addButton(withTitle: "Lưu")
        alert.addButton(withTitle: "Huỷ")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            showAlert("Key không hợp lệ", "Key trống hoặc có khoảng trắng.")
            return
        }
        guard KeyStore.save(key) else {
            showAlert("Không lưu được vào Keychain", "Thử lại, hoặc kiểm tra Keychain Access.")
            return
        }
        forgetCopiedSecret(key)
    }

    @objc private func deleteAPIKey() {
        KeyStore.delete()
        if engine == .haiku { engine = .apple }
    }

    /// The key was most likely copied from a browser, so it sits in the stack and on the
    /// clipboard: remove it from both.
    private func forgetCopiedSecret(_ secret: String) {
        while let index = store.items.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespacesAndNewlines) == secret
        }) {
            store.remove(at: index)
        }
        let pasteboard = NSPasteboard.general
        if pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == secret {
            pasteboard.clearContents()
            watcher.resync()
        }
    }

    /// An accessory app has no visible menu bar, but ⌘V/⌘C/⌘A in text fields (the API key
    /// field) still need an Edit menu to route through.
    private func installEditMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    // MARK: Clear on lock / sleep / user switch

    private func observeLockAndSleep() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(sessionLocked(_:)),
            name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sessionLocked(_:)),
                              name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionLocked(_:)),
                              name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    @objc private func sessionLocked(_ notification: Notification) {
        guard clearOnLock else { return }
        bezel.cancel()
        store.clear()
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        var clipboardDenied = false
        if #available(macOS 15.4, *) {
            clipboardDenied = NSPasteboard.general.accessBehavior == .alwaysDeny
        }
        let state = ClipMenuState(
            clips: store.items,
            capacity: store.capacity,
            isPaused: watcher.isPaused,
            autoPaste: autoPaste,
            needsAccessibility: !Paster.hasPermission,
            clearOnLock: clearOnLock,
            launchAtLogin: SMAppService.mainApp.status == .enabled,
            hotKeyMissing: hotKey == nil,
            translateHotKeyMissing: translateHotKey == nil,
            clipboardDenied: clipboardDenied,
            engineIsHaiku: engine == .haiku,
            haikuKeyReady: KeyStore.hasKey(),
            shortcutLabel: Shortcut.label,
            translateLabel: TranslateShortcut.label)
        let actions = ClipMenuActions(
            target: self,
            pick: #selector(pickFromMenu(_:)),
            togglePause: #selector(togglePause),
            toggleAutoPaste: #selector(toggleAutoPaste),
            grantAccessibility: #selector(grantAccessibility),
            toggleClearOnLock: #selector(toggleClearOnLock),
            toggleLaunchAtLogin: #selector(toggleLaunchAtLogin),
            useApple: #selector(useApple),
            useHaiku: #selector(useHaiku),
            enterAPIKey: #selector(enterAPIKey),
            deleteAPIKey: #selector(deleteAPIKey),
            clearAll: #selector(clearAll),
            quit: #selector(quit))
        ClipMenu.populate(menu, state: state, actions: actions)
    }

    @objc private func pickFromMenu(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        choose(text)
    }

    @objc private func togglePause() {
        watcher.isPaused.toggle()
    }

    @objc private func toggleAutoPaste() {
        autoPaste.toggle()
        if autoPaste && !Paster.hasPermission { grantAccessibility() }
    }

    @objc private func grantAccessibility() {
        if !Paster.requestPermission() {
            Paster.openAccessibilitySettings()
        }
    }

    @objc private func toggleClearOnLock() {
        clearOnLock.toggle()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showAlert("Không đổi được “Mở cùng macOS”", error.localizedDescription)
        }
    }

    @objc private func clearAll() {
        store.clear()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showAlert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}

import AppKit
import Carbon.HIToolbox
import WebKit

/// Clipboard stack (merged from ClipStack): ⌘⇧V bezel, quick EN → VI translation (⌃⇧T twice),
/// and the Clip tab of the popover (ClipBridge below gives the page the history only when it asks).
///
/// History lives only in RAM, is never written to disk and is never handed to the web page.
/// Since the merge it shares a process with Dev Tools (which has network access): the old
/// sandbox guarantee no longer applies, so the code itself must never send `store` anywhere.
@MainActor
final class ClipController: NSObject {
    /// Same as Jumpcut on this Mac: ⌘⇧V. Hold ⌘⇧ and press V to walk back, release to paste.
    private enum Shortcut {
        static let keyCode = UInt32(kVK_ANSI_V)
        static let carbonModifiers = UInt32(cmdKey | shiftKey)
        static let holdModifiers: NSEvent.ModifierFlags = [.command, .shift]
        static let holdSymbol = "⌘⇧"
        static let label = "⌘⇧V"
    }

    /// ⌃⇧T twice (DeepL-style). Not ⌘⇧T (reopen tab in browsers), not ⌃⌥T (opens Dev Tools).
    private enum TranslateShortcut {
        static let keyCode = UInt32(kVK_ANSI_T)
        static let carbonModifiers = UInt32(controlKey | shiftKey)
        static let doublePressWindow: TimeInterval = 0.5
        static let label = "⌃⇧T T"
    }

    /// Only these switches are persisted. Prefixed: Dev Tools shares the same UserDefaults.
    private enum Pref {
        static let autoPaste = "clip.autoPaste"
        static let clearOnLock = "clip.clearOnLock"
        static let translateEngine = "clip.translateEngine"
    }

    private let store = ClipStore()
    private let watcher = PasteboardWatcher()
    private var bezel: BezelController!
    private var hotKey: HotKey?
    private var translateHotKey: HotKey?
    private var lastTranslatePress: Date?
    private var isTranslating = false
    private lazy var grabber = SelectionGrabber(watcher: watcher)
    private let appleTranslator = AppleTranslator()
    private let haikuClient = HaikuClient()
    private let translatePanel = TranslatePanel()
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

    func start() {
        defaults.register(defaults: [Pref.autoPaste: true, Pref.clearOnLock: true,
                                     Pref.translateEngine: TranslateEngine.apple.rawValue])
        bezel = BezelController(store: store, holdModifiers: Shortcut.holdModifiers,
                                holdSymbol: Shortcut.holdSymbol) { [weak self] text in self?.choose(text) }
        bezel.willAutoPaste = { [weak self] in self?.canAutoPaste ?? false }

        watcher.onText = { [weak self] text in self?.store.push(text); self?.onChange?() }
        watcher.start()

        hotKey = HotKey(id: 1, keyCode: Shortcut.keyCode, modifiers: Shortcut.carbonModifiers) { [weak self] in
            self?.bezel.trigger()
        }
        translateHotKey = HotKey(id: 2, keyCode: TranslateShortcut.keyCode,
                                 modifiers: TranslateShortcut.carbonModifiers) { [weak self] in
            self?.translatePressed()
        }
        translatePanel.onCopy = { [weak self] translation in
            self?.store.push(translation)
            self?.watcher.write(translation)
        }
        // Apple ⇄ Claude Haiku in the panel header: remember the choice and translate the same text again.
        translatePanel.onEngine = { [weak self] engine, source in
            guard let self else { return }
            self.engine = engine
            Task { await self.translate(source) }
        }
        translatePanel.onOpen = { [weak self] decoded, source in
            self?.onOpenTool?(Self.tool(for: decoded.kind), source)
        }
        observeLockAndSleep()

    }

    func stop() { store.clear() }

    // MARK: Clip tab of the popover

    /// Called whenever the history or a switch changes, so an open Clip tab can repaint.
    var onChange: (() -> Void)?
    /// Called before a clip chosen in the popover is pasted: the popover must close and give focus back.
    var onPickFromPage: (() -> Void)?
    /// "Open in Dev Tools" in the ⌃⇧T panel: which page tool fits the decoded value (ts, jwt, json, b64, url) and the value.
    var onOpenTool: ((String, String) -> Void)?

    /// What the Clip tab shows. The history crosses into the page only while it asks for it.
    func snapshot() -> [String: Any] {
        var clipboardDenied = false
        if #available(macOS 15.4, *) { clipboardDenied = NSPasteboard.general.accessBehavior == .alwaysDeny }
        return [
            "items": store.items.map { text -> [String: Any] in
                let kind = ClipKind.of(text)
                return ["text": text, "kind": kind.label, "k": "\(kind)", "sub": ClipFormat.menuSubtitle(text, kind: kind)]
            },
            "capacity": store.capacity, "paused": watcher.isPaused,
            "autoPaste": autoPaste, "needsAccessibility": !Paster.hasPermission, "clearOnLock": clearOnLock,
            "hotKeyMissing": hotKey == nil, "translateHotKeyMissing": translateHotKey == nil,
            "clipboardDenied": clipboardDenied, "engine": engine.rawValue, "haikuKeyReady": KeyStore.hasKey(),
            "shortcut": Shortcut.label, "translateShortcut": TranslateShortcut.label,
        ]
    }

    /// Page → app. Clips are named by their text, not an index: the stack can shift meanwhile.
    func handle(_ body: [String: Any]) {
        if let text = body["pick"] as? String {
            onPickFromPage?()
            choose(text)
        } else if let text = body["copy"] as? String {
            store.push(text); watcher.write(text)
        } else if let text = body["remove"] as? String, let i = store.items.firstIndex(of: text) {
            store.remove(at: i)
        } else if body["clear"] != nil { store.clear() }
        else if body["pause"] != nil { togglePause() }
        else if body["autoPaste"] != nil { toggleAutoPaste() }
        else if body["clearOnLock"] != nil { toggleClearOnLock() }
        else if body["grant"] != nil { grantAccessibility() }
        else if let e = body["engine"] as? String { e == "haiku" ? useHaiku() : useApple() }
        else if body["enterKey"] != nil { enterAPIKey() }
        else if body["deleteKey"] != nil { deleteAPIKey() }
        onChange?()
    }

    // MARK: Choosing a clip

    /// Chooses by content, not index: the stack can shift while the menu/bezel is open.
    private func choose(_ text: String) {
        store.push(text)
        watcher.write(text)
        guard canAutoPaste else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { Paster.sendCommandV() }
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
        do { source = try await grabber.grab() } catch {
            translatePanel.showError((error as? TranslateError)?.message ?? "\(error)", engine: engine)
            return
        }
        if let decoded = SelectionDecode.decode(source) {   // a timestamp or a token: decode it, nothing to translate
            translatePanel.showDecoded(source: source, decoded)
            return
        }
        await translate(source)
    }

    /// The page tool for a decoded kind. Kinds are labels (some bilingual): their stable prefixes decide.
    static func tool(for kind: String) -> String {
        if kind.hasPrefix("Timestamp") || kind.hasPrefix("Mongo") { return "ts" }
        if kind.hasPrefix("JWT") { return "jwt" }
        if kind.hasPrefix("Base64") { return "b64" }
        if kind.hasPrefix("JSON") { return "json" }
        return "url"
    }

    /// Translates `source` with the current engine into the panel (also used when the engine is switched there).
    private func translate(_ source: String) async {
        let engine = self.engine
        translatePanel.showLoading(source: source, engine: engine, entry: WordLookup.lookup(source))
        do {
            switch engine {
            case .apple:
                translatePanel.showResult(try await appleTranslator.translate(source))
            case .haiku:
                guard let key = KeyStore.read() else {
                    throw TranslateError(message: L("No API key yet: Clip › Settings › Claude Haiku › Enter API key", "Chưa có API key: Kho › Cài đặt › Claude Haiku › Nhập API key"))
                }
                let reply = try await haikuClient.translate(source, apiKey: key)
                translatePanel.showResult(reply.translation, terms: reply.terms)
            }
        } catch {
            translatePanel.showError((error as? TranslateError)?.message ?? "\(error)", source: source, engine: engine)
        }
    }

    // MARK: Actions

    @objc private func togglePause() { watcher.isPaused.toggle() }
    @objc private func toggleAutoPaste() {
        autoPaste.toggle()
        if autoPaste && !Paster.hasPermission { grantAccessibility() }
    }
    @objc private func grantAccessibility() {
        if !Paster.requestPermission() { Paster.openAccessibilitySettings() }
    }
    @objc private func toggleClearOnLock() { clearOnLock.toggle() }
    @objc private func clearAll() { store.clear() }
    @objc private func useApple() { engine = .apple }
    @objc private func useHaiku() {
        engine = .haiku
        if !KeyStore.hasKey() { enterAPIKey() }
    }

    @objc private func enterAPIKey() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("Claude (Anthropic) API key", "API key Claude (Anthropic)")
        alert.informativeText = L("Paste the API key (sk-ant-…). The key is stored in the macOS Keychain. It is only used when you pick Claude Haiku to translate: your selected text is then sent to Anthropic.", "Dán API key (sk-ant-…). Key được cất trong Keychain của macOS. Chỉ dùng khi chọn dịch bằng Claude Haiku: khi đó text bạn bôi đen được gửi lên Anthropic.")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = L("e.g. sk-ant-...", "VD: sk-ant-...")
        alert.accessoryView = field
        alert.addButton(withTitle: L("Save", "Lưu"))
        alert.addButton(withTitle: L("Cancel", "Huỷ"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
            return showAlert(L("Invalid key", "Key không hợp lệ"), L("The key is empty or contains whitespace.", "Key trống hoặc có khoảng trắng."))
        }
        guard KeyStore.save(key) else {
            return showAlert(L("Couldn't save to the Keychain", "Không lưu được vào Keychain"), L("Try again, or check Keychain Access.", "Thử lại, hoặc kiểm tra Keychain Access."))
        }
        forgetCopied(key)
    }

    @objc private func deleteAPIKey() {
        KeyStore.delete()
        if engine == .haiku { engine = .apple }
    }

    /// The pasteboard was written outside the watcher (the vault): treat it as seen, record nothing.
    func markPasteboardSeen() { watcher.resync() }

    /// A secret (API key, vault value) was most likely copied from a browser, so it sits in the stack and on
    /// the clipboard: remove it from both.
    func forgetCopied(_ copied: String) {
        let secret = copied.trimmingCharacters(in: .whitespacesAndNewlines)
        while let index = store.items.firstIndex(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == secret }) {
            store.remove(at: index)
        }
        let pasteboard = NSPasteboard.general
        if pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) == secret {
            pasteboard.clearContents()
            watcher.resync()
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    // MARK: Clear on lock / sleep / user switch

    private func observeLockAndSleep() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(sessionLocked(_:)), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sessionLocked(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(sessionLocked(_:)), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    }

    @objc private func sessionLocked(_ notification: Notification) {
        guard clearOnLock else { return }
        bezel.cancel()
        store.clear()
    }
}

/// Page → app for the Clip tab: "state" → snapshot; {pick|copy|remove: text}, {clear|pause|autoPaste|clearOnLock|grant|enterKey|deleteKey: true},
/// {engine: "apple"|"haiku"} → the new snapshot.
final class ClipHistoryBridge: NSObject, WKScriptMessageHandlerWithReply {
    let clip: ClipController
    init(_ clip: ClipController) { self.clip = clip }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            if let body = m.body as? [String: Any] { clip.handle(body) }
            replyHandler(clip.snapshot(), nil)
        }
    }
}

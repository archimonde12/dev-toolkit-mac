import AppKit
import LocalAuthentication
import WebKit

/// Long-lived secrets in the login keychain, named like environment variables (GITHUB_TOKEN).
///
/// Why the login keychain and an app-side gate, not a keychain item with `.userPresence`:
/// access-controlled items live in the data-protection keychain, which needs a keychain-access-groups
/// entitlement backed by an Apple team ID. This app is signed with a local certificate, and there
/// `SecItemAdd` fails with -34018 (errSecMissingEntitlement). So the items are protected like any other
/// login-keychain password (encrypted at rest, other apps get a keychain prompt), and this app asks for
/// Touch ID or the Mac password itself before it reads, replaces or deletes one.
enum VaultStore {
    static let service = "local.devtools.vault"

    struct Entry {
        var name: String
        var note: String
        var kinds: [VaultKind]
        var modified: Date?
    }

    private static func base(_ name: String? = nil) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service]
        if let name { q[kSecAttrAccount as String] = name }
        return q
    }

    /// Names and notes only: the values stay encrypted, so this needs no unlock.
    static func list() -> [Entry] {
        var q = base()
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let rows = result as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let name = row[kSecAttrAccount as String] as? String else { return nil }
            return Entry(name: name, note: row[kSecAttrComment as String] as? String ?? "",
                         kinds: VaultKind.of(stored: row[kSecAttrDescription as String] as? String, name: name),
                         modified: row[kSecAttrModificationDate as String] as? Date)
        }.sorted { $0.name < $1.name }
    }

    static func exists(_ name: String) -> Bool {
        SecItemCopyMatching(base(name) as CFDictionary, nil) == errSecSuccess
    }

    static func read(_ name: String) -> String? {
        var q = base(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Adds the entry, or replaces its value, note and kind when it exists.
    /// value nil: keep the stored value, change only the note and kind (an existing entry only).
    static func save(_ name: String, value: String?, note: String, kinds: Set<VaultKind>) -> OSStatus {
        var attrs: [String: Any] = [kSecAttrComment as String: note,
                                    kSecAttrDescription as String: VaultKind.encode(kinds),
                                    kSecAttrLabel as String: "Dev Tools · \(name)"]
        if let value { attrs[kSecValueData as String] = Data(value.utf8) }
        if exists(name) {
            return SecItemUpdate(base(name) as CFDictionary, attrs as CFDictionary)
        }
        guard value != nil else { return errSecItemNotFound }
        var item = base(name).merging(attrs) { $1 }
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(item as CFDictionary, nil)
    }

    @discardableResult
    static func delete(_ name: String) -> Bool {
        SecItemDelete(base(name) as CFDictionary) == errSecSuccess
    }
}

/// The vault tab's actions. Values never reach the web page: it gets names, notes and dates only.
/// Values are typed into native dialogs and leave the vault only onto the pasteboard, marked concealed.
@MainActor
final class VaultController {
    /// A copied value is wiped from the clipboard after this long, unless something else was copied since.
    static let clearAfter: TimeInterval = 45

    private let clip: ClipController
    /// The list changed: the page reloads it.
    var onChange: () -> Void = {}
    /// One-line result for the page's toast.
    var onNotice: (String) -> Void = { _ in }

    init(clip: ClipController) { self.clip = clip }

    func entries() -> [[String: Any]] {
        VaultStore.list().map { e in
            ["name": e.name, "note": e.note, "kinds": e.kinds.map(\.rawValue), "modified": (e.modified?.timeIntervalSince1970 ?? 0) * 1000]
        }
    }

    func handle(_ body: [String: Any]) {
        if let name = body["copy"] as? String { copy(name) }
        else if body["add"] != nil { add() }
        else if let name = body["edit"] as? String { edit(name) }
        else if let name = body["remove"] as? String { remove(name) }
    }

    // MARK: Unlock

    /// Touch ID, or the Mac password when Touch ID is unavailable or declined. Asked for every action:
    /// nothing stays unlocked in between.
    private func unlock(_ reason: String, then action: @escaping @MainActor () -> Void) {
        let context = LAContext()
        context.localizedCancelTitle = L("Cancel", "Huỷ")
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return alert(L("Can't authenticate", "Không xác thực được"), L("This Mac has no login password or Touch ID set, so the Vault can't open.", "Máy chưa đặt mật khẩu đăng nhập hay Touch ID, nên Két không mở được."))
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, err in
            Task { @MainActor in
                if ok { action(); return }
                let code = (err as? LAError)?.code
                if code == .userCancel || code == .systemCancel || code == .appCancel { return }
                self.onNotice(L("Couldn't open the Vault: authentication failed.", "Chưa mở được Két: xác thực không thành công."))
            }
        }
    }

    // MARK: Copy a value

    /// Only ever copies: you paste it yourself (⌘V) where it belongs.
    private func copy(_ name: String) {
        guard VaultStore.exists(name) else { onChange(); return onNotice(L("\(name) is no longer in the Vault.", "\(name) không còn trong Két.")) }
        unlock(L("use \(name) from the Vault", "dùng \(name) trong Két")) { [self] in
            guard let value = VaultStore.read(name) else {
                return alert(L("Couldn't read \(name)", "Không đọc được \(name)"), L("Keychain refused. Open Keychain Access and search for \"\(VaultStore.service)\".", "Keychain từ chối. Mở Keychain Access, tìm \"\(VaultStore.service)\"."))
            }
            let count = writeConcealed(value)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.clearAfter) { [weak self] in self?.clearIfUnchanged(count) }
            onNotice(L("Copied \(name). The clipboard clears itself in \(Int(Self.clearAfter)) s.", "Đã chép \(name). Clipboard tự xoá sau \(Int(Self.clearAfter)) giây."))
        }
    }

    /// Plain text plus the nspasteboard.org markers: the Kho history and other clipboard managers skip it.
    private func writeConcealed(_ value: String) -> Int {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        clip.markPasteboardSeen()
        return pb.changeCount
    }

    private func clearIfUnchanged(_ count: Int) {
        let pb = NSPasteboard.general
        guard pb.changeCount == count else { return }   // something else was copied since: leave it
        pb.clearContents()
        clip.markPasteboardSeen()
    }

    // MARK: Add, replace, delete

    private func add() {
        var form = Form()
        while let filled = ask(form, editing: nil) {
            form = filled
            let name = VaultName.normalize(form.name)
            if let problem = VaultName.problem(name) { alert(L("Invalid name", "Tên chưa hợp lệ"), problem); continue }
            guard let value = form.value else { continue }
            let kinds = form.kinds.isEmpty ? [VaultKind.guess(name)] : form.kinds
            if VaultStore.exists(name) {
                guard confirm(L("\(name) is already in the Vault", "\(name) đã có trong Két"), L("Saving replaces the old value, and the old value is lost for good.", "Lưu sẽ thay giá trị cũ, và giá trị cũ mất hẳn."), button: L("Replace value", "Thay giá trị")) else { continue }
                return unlock(L("replace the value of \(name) in the Vault", "thay giá trị \(name) trong Két")) { [self] in store(name, value, form.note, kinds) }
            }
            return store(name, value, form.note, kinds)
        }
    }

    private func edit(_ name: String) {
        guard VaultStore.exists(name) else { onChange(); return onNotice(L("\(name) is no longer in the Vault.", "\(name) không còn trong Két.")) }
        let entry = VaultStore.list().first { $0.name == name }
        var form = Form(name: name, note: entry?.note ?? "", kinds: Set(entry?.kinds ?? [VaultKind.guess(name)]))
        while let filled = ask(form, editing: name) {
            form = filled
            guard form.value != nil || form.keepValue else { continue }
            let kinds = form.kinds.isEmpty ? [VaultKind.guess(name)] : form.kinds
            return unlock(L("edit \(name) in the Vault", "sửa \(name) trong Két")) { [self] in store(name, form.value, form.note, kinds) }
        }
    }

    private func remove(_ name: String) {
        guard confirm(L("Delete \(name) from the Vault?", "Xoá \(name) khỏi Két?"), L("The value is deleted from the Keychain for good and can't be recovered.", "Giá trị bị xoá hẳn khỏi Keychain, không lấy lại được."), button: L("Delete", "Xoá"), destructive: true) else { return }
        unlock(L("delete \(name) from the Vault", "xoá \(name) khỏi Két")) { [self] in
            VaultStore.delete(name)
            onChange()
            onNotice(L("Deleted \(name).", "Đã xoá \(name)."))
        }
    }

    private func store(_ name: String, _ value: String?, _ note: String, _ kinds: Set<VaultKind>) {
        let status = VaultStore.save(name, value: value, note: note, kinds: kinds)
        guard status == errSecSuccess else {
            return alert(L("Couldn't save to the Keychain", "Không lưu được vào Keychain"), L("Error code \(status). Try again, or open Keychain Access to check.", "Mã lỗi \(status). Thử lại, hoặc mở Keychain Access để kiểm tra."))
        }
        if let value { clip.forgetCopied(value) }   // the value was most likely copied from somewhere: drop it from the history
        onChange()
        onNotice(L("Saved \(name).", "Đã lưu \(name)."))
    }

    // MARK: Dialogs

    struct Form {
        var name = ""
        var note = ""
        /// Empty: guess from the name when saving.
        var kinds: Set<VaultKind> = []
        /// nil: nothing usable was given.
        var value: String?
        /// Editing with the value left empty: keep the stored one, change only the note and kind.
        var keepValue = false
    }

    /// The add/replace dialog. Keeps what was typed when it comes back after an error.
    /// "Dùng clipboard" takes the value from the clipboard: secure fields drop line breaks, keys and
    /// certificates do not.
    private func ask(_ form: Form, editing: String?) -> Form? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = editing.map { L("Edit \($0)", "Sửa \($0)") } ?? L("Add to the Vault", "Thêm vào Két")
        alert.informativeText = L("The value is stored in the macOS Keychain. Every use, edit or delete asks for Touch ID or the Mac password.", "Giá trị được cất trong Keychain của macOS. Mỗi lần dùng, sửa hay xoá đều hỏi Touch ID hoặc mật khẩu máy.")

        let nameField = NSTextField(string: editing ?? form.name)
        nameField.placeholderString = L("e.g. GITHUB_TOKEN", "VD: GITHUB_TOKEN")
        nameField.isEnabled = editing == nil
        let valueField = NSSecureTextField(string: form.value ?? "")   // kept when the dialog comes back after an error
        valueField.placeholderString = editing == nil ? L("Paste the value, or click Use clipboard", "Dán giá trị, hoặc bấm Dùng clipboard") : L("Leave empty to keep the old value", "Để trống: giữ giá trị cũ")
        // Kinds: one checkbox each, several allowed. None ticked when saving → guessed from the name (GITHUB_TOKEN → Token).
        let boxes = VaultKind.allCases.map { kind -> NSButton in
            let b = NSButton(checkboxWithTitle: kind.label, target: nil, action: nil)
            b.state = form.kinds.contains(kind) ? .on : .off
            b.toolTip = kind.menuTitle
            return b
        }
        let kindGrid = NSGridView(views: [Array(boxes[0..<3]), Array(boxes[3..<6])])
        kindGrid.columnSpacing = 14
        kindGrid.rowSpacing = 4
        let noteField = NSTextField(string: form.note)
        noteField.placeholderString = L("Optional. e.g. repo read token, expires 03/2027", "Không bắt buộc. VD: token đọc repo, hết hạn 03/2027")
        for f in [nameField, valueField, noteField] as [NSView] { f.translatesAutoresizingMaskIntoConstraints = false }

        let stack = NSStackView(views: [label(L("Name", "Tên")), nameField, label(L("Type (pick several; leave empty to guess from the name)", "Loại (chọn được nhiều, bỏ trống thì tự nhận theo tên)")), kindGrid, label(L("Value", "Giá trị")), valueField, label(L("Note", "Ghi chú")), noteField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.setCustomSpacing(10, after: nameField)
        stack.setCustomSpacing(10, after: kindGrid)
        stack.setCustomSpacing(10, after: valueField)
        stack.frame = NSRect(x: 0, y: 0, width: 340, height: 226)
        for f in [nameField, valueField, noteField] { f.widthAnchor.constraint(equalToConstant: 340).isActive = true }
        alert.accessoryView = stack
        alert.addButton(withTitle: L("Save", "Lưu"))
        alert.addButton(withTitle: L("Cancel", "Huỷ"))
        alert.addButton(withTitle: L("Use clipboard", "Dùng clipboard"))
        alert.window.initialFirstResponder = editing == nil ? nameField : valueField

        let response = alert.runModal()
        guard response != .alertSecondButtonReturn else { return nil }
        var out = Form(name: nameField.stringValue, note: noteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                       kinds: Set(zip(VaultKind.allCases, boxes).filter { $0.1.state == .on }.map(\.0)))
        if response == .alertThirdButtonReturn {
            let text = NSPasteboard.general.string(forType: .string) ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.alert(L("The clipboard is empty", "Clipboard đang trống"), L("Copy the value first (⌘C), then click Use clipboard.", "Chép giá trị trước (⌘C), rồi bấm Dùng clipboard."))
                return out
            }
            out.value = text.trimmingCharacters(in: .newlines)
        } else {
            let text = valueField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty && editing != nil { out.keepValue = true; return out }
            if text.isEmpty { self.alert(L("No value yet", "Chưa có giá trị"), L("Paste the value into the Value field, or click Use clipboard.", "Dán giá trị vào ô Giá trị, hoặc bấm Dùng clipboard.")); return out }
            out.value = text
        }
        return out
    }

    private func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        return l
    }

    private func confirm(_ title: String, _ message: String, button: String, destructive: Bool = false) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.alertStyle = destructive ? .critical : .warning
        a.addButton(withTitle: button).hasDestructiveAction = destructive
        a.addButton(withTitle: L("Cancel", "Huỷ"))
        return a.runModal() == .alertFirstButtonReturn
    }

    private func alert(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }
}

/// Page → app for the Két tab: "list" → entries; {copy|edit|remove: name}, {add: true} → entries now,
/// the action finishes later (dialogs, unlock) and the page is told through onChange / onNotice.
final class VaultBridge: NSObject, WKScriptMessageHandlerWithReply {
    let vault: VaultController
    init(_ vault: VaultController) { self.vault = vault }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            let entries = vault.entries()
            replyHandler(entries, nil)   // reply first: the dialogs below run a modal loop
            if let body = m.body as? [String: Any] {
                DispatchQueue.main.async { self.vault.handle(body) }
            }
        }
    }
}

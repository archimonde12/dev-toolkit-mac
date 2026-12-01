import Foundation

/// `ClipStack --selftest`: checks the translate plumbing inside the real signed, sandboxed bundle.
/// Never touches the network: the XPC check sends an over-long text that the service rejects
/// before it builds any request.
@MainActor
enum SelfTest {
    static func run() async -> Int32 {
        var failures = 0
        func report(_ ok: Bool, _ label: String, _ detail: String) {
            if !ok { failures += 1 }
            print("\(ok ? "✔" : "✘") \(label): \(detail)")
        }

        print("HOME \(NSHomeDirectory())")

        // 1. Apple on-device translation, inside the sandbox (no network entitlement)
        do {
            let vi = try await AppleTranslator().translate("Copy the selected text to the clipboard.")
            report(!vi.isEmpty, "Apple dịch offline", vi)
        } catch {
            report(false, "Apple dịch offline", (error as? TranslateError)?.message ?? "\(error)")
        }

        // 2. XPC round trip to HaikuService.xpc (rejected before any request → no network)
        do {
            let tooLong = String(repeating: "a", count: 8_001)
            _ = try await HaikuClient().translate(tooLong, apiKey: "selftest-not-a-key")
            report(false, "XPC tới HaikuService", "service lẽ ra phải từ chối")
        } catch {
            let message = (error as? TranslateError)?.message ?? "\(error)"
            report(message.contains("quá dài"), "XPC tới HaikuService", message)
        }

        // 3. Keychain on a separate test account
        let account = "selftest"
        let saved = KeyStore.save("selftest-value", account: account)
        let exists = KeyStore.hasKey(account: account)
        let readBack = KeyStore.read(account: account)
        KeyStore.delete(account: account)
        let gone = !KeyStore.hasKey(account: account)
        report(saved && exists && readBack == "selftest-value" && gone, "Keychain",
               "lưu \(saved) · có \(exists) · đọc \(readBack == "selftest-value") · xoá \(gone)")

        print(failures == 0 ? "SELFTEST OK" : "SELFTEST: \(failures) lỗi")
        return failures == 0 ? 0 : 1
    }
}

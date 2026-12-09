import Foundation
import Security
import Translation

enum TranslateEngine: String {
    case apple   // on-device, nothing leaves the Mac
    case haiku   // Claude Haiku: the selected text is sent to Anthropic

    var label: String {
        switch self {
        case .apple: return L("Apple · offline, stays on this Mac", "Apple · offline, không rời máy")
        case .haiku: return L("Claude Haiku · sent to Anthropic", "Claude Haiku · đã gửi lên Anthropic")
        }
    }
}

struct TranslateError: Error {
    let message: String
}

/// Apple Translation framework, on-device: nothing leaves the Mac.
@MainActor
final class AppleTranslator {
    private let source = Locale.Language(identifier: "en")
    private let target = Locale.Language(identifier: "vi")
    private var session: TranslationSession?

    func translate(_ text: String) async throws -> String {
        let status = await LanguageAvailability().status(from: source, to: target)
        guard status == .installed else {
            throw TranslateError(message: L("The English → Vietnamese language pack isn't on this Mac. Download it in System Settings › General › Language & Region › Translation Languages.", "Chưa có gói dịch Anh → Việt trên máy. Tải trong Cài đặt hệ thống › Cài đặt chung › Ngôn ngữ & Vùng › Ngôn ngữ dịch."))
        }
        let session = self.session ?? TranslationSession(installedSource: source, target: target)
        self.session = session
        do {
            return try await session.translate(text).targetText
        } catch {
            self.session = nil
            throw TranslateError(message: L("Apple couldn't translate: \(error.localizedDescription)", "Apple không dịch được: \(error.localizedDescription)"))
        }
    }
}

/// Sends the selected text (and only that) to api.anthropic.com. Ephemeral session: no cache, no cookies.
/// Runs in the Dev Tools process; the clipboard history is never part of a request.
@MainActor
final class HaikuClient {
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    /// The translation, plus notes on hard terms when Claude added any.
    func translate(_ text: String, apiKey: String) async throws -> (translation: String, terms: [HaikuAPI.Term]) {
        guard text.count <= HaikuAPI.maxInputCharacters else {
            throw TranslateError(message: L("The text is too long (> \(HaikuAPI.maxInputCharacters) characters).", "Đoạn text quá dài (> \(HaikuAPI.maxInputCharacters) ký tự)."))
        }
        guard let request = try? HaikuAPI.makeRequest(text: text, apiKey: apiKey) else {
            throw TranslateError(message: L("Couldn't build the request.", "Không tạo được yêu cầu."))
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw TranslateError(message: L("Couldn't connect to Anthropic: \(error.localizedDescription)", "Không kết nối được tới Anthropic: \(error.localizedDescription)")) }
        switch HaikuAPI.parse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data) {
        case .translated(let reply): return HaikuAPI.splitTerms(reply)
        case .failed(let message): throw TranslateError(message: message)
        }
    }
}

/// The Anthropic API key lives in the macOS Keychain, never in files or UserDefaults.
enum KeyStore {
    static let defaultAccount = "anthropic-api-key"

    private static func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.clipstack",  // same item the standalone ClipStack used
            kSecAttrAccount as String: account,
        ]
    }

    static func read(account: String = defaultAccount) -> String? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String, account: String = defaultAccount) -> Bool {
        delete(account: account)
        var item = base(account)
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete(account: String = defaultAccount) {
        SecItemDelete(base(account) as CFDictionary)
    }

    /// Existence check without decrypting the secret (used every time the menu opens).
    static func hasKey(account: String = defaultAccount) -> Bool {
        SecItemCopyMatching(base(account) as CFDictionary, nil) == errSecSuccess
    }
}

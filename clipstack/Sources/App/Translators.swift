import Foundation
import Security
import Translation

enum TranslateEngine: String {
    case apple   // on-device, nothing leaves the Mac
    case haiku   // Claude Haiku via HaikuService.xpc: the text is sent to Anthropic

    var label: String {
        switch self {
        case .apple: return "Apple · offline, không rời máy"
        case .haiku: return "Claude Haiku · đã gửi lên Anthropic"
        }
    }
}

struct TranslateError: Error {
    let message: String
}

/// Apple Translation framework, on-device. Runs inside the sandbox with no network entitlement.
@MainActor
final class AppleTranslator {
    private let source = Locale.Language(identifier: "en")
    private let target = Locale.Language(identifier: "vi")
    private var session: TranslationSession?

    func translate(_ text: String) async throws -> String {
        let status = await LanguageAvailability().status(from: source, to: target)
        guard status == .installed else {
            throw TranslateError(message: "Chưa có gói dịch Anh → Việt trên máy. Tải trong Cài đặt hệ thống › Cài đặt chung › Ngôn ngữ & Vùng › Ngôn ngữ dịch.")
        }
        let session = self.session ?? TranslationSession(installedSource: source, target: target)
        self.session = session
        do {
            return try await session.translate(text).targetText
        } catch {
            self.session = nil
            throw TranslateError(message: "Apple không dịch được: \(error.localizedDescription)")
        }
    }
}

/// Talks to the bundled HaikuService.xpc — this process itself never opens a socket.
@MainActor
final class HaikuClient {
    private var connection: NSXPCConnection?

    func translate(_ text: String, apiKey: String) async throws -> String {
        let connection = currentConnection()
        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            let finish: (Result<String, TranslateError>) -> Void = { result in
                DispatchQueue.main.async {
                    guard !finished else { return }
                    finished = true
                    continuation.resume(with: result.mapError { $0 as Error })
                }
            }
            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                finish(.failure(TranslateError(message: "Dịch vụ Haiku không phản hồi: \(error.localizedDescription)")))
            } as? HaikuTranslating
            guard let proxy else {
                finish(.failure(TranslateError(message: "Không mở được dịch vụ Haiku.")))
                return
            }
            proxy.translate(text, apiKey: apiKey) { translation, message in
                if let translation {
                    finish(.success(translation))
                } else {
                    finish(.failure(TranslateError(message: message ?? "Lỗi không rõ.")))
                }
            }
        }
    }

    private func currentConnection() -> NSXPCConnection {
        if let connection { return connection }
        let connection = NSXPCConnection(serviceName: HaikuService.bundleID)
        connection.remoteObjectInterface = NSXPCInterface(with: HaikuTranslating.self)
        connection.invalidationHandler = { [weak self] in
            DispatchQueue.main.async { self?.connection = nil }
        }
        connection.resume()
        self.connection = connection
        return connection
    }
}

/// The Anthropic API key lives in the macOS Keychain, never in files or UserDefaults.
enum KeyStore {
    static let defaultAccount = "anthropic-api-key"

    private static func base(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.clipstack",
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

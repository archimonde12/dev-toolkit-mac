import Foundation

// HaikuService.xpc — the ONLY ClipStack process allowed to open network connections.
// It can only be reached by its containing app (launchd scopes bundled XPC services).
// It never touches the clipboard and keeps nothing: ephemeral session, no cache, no cookies.

final class Translator: NSObject, HaikuTranslating {
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    func translate(_ text: String, apiKey: String, reply: @escaping (String?, String?) -> Void) {
        guard text.count <= HaikuAPI.maxInputCharacters else {
            reply(nil, "Đoạn text quá dài (> \(HaikuAPI.maxInputCharacters) ký tự).")
            return
        }
        let request: URLRequest
        do {
            request = try HaikuAPI.makeRequest(text: text, apiKey: apiKey)
        } catch {
            reply(nil, "Không tạo được yêu cầu.")
            return
        }
        session.dataTask(with: request) { data, response, error in
            if let error {
                reply(nil, "Không kết nối được tới Anthropic: \(error.localizedDescription)")
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch HaikuAPI.parse(status: status, data: data ?? Data()) {
            case .translated(let translation): reply(translation, nil)
            case .failed(let message): reply(nil, message)
            }
        }.resume()
    }
}

final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: HaikuTranslating.self)
        connection.exportedObject = Translator()
        connection.resume()
        return true
    }
}

let serviceDelegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = serviceDelegate
listener.resume()

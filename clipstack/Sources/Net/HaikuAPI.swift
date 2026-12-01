import Foundation

/// Claude Haiku translation request/response (raw HTTP — there is no official Swift SDK).
/// Compiled ONLY into HaikuService.xpc and the tests, never into the main app.
enum HaikuAPI {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let model = "claude-haiku-5-5"
    static let apiVersion = "2026-10-21"
    static let maxInputCharacters = 8_000

    static let systemPrompt = """
    You translate English text into natural Vietnamese.
    Reply with the Vietnamese translation only: no notes, no quotes, no explanation.
    Keep line breaks, lists, code, URLs, numbers and proper nouns as they are.
    If part of the text is already Vietnamese or is code, leave that part unchanged.
    """

    enum Outcome: Equatable {
        case translated(String)
        case failed(String)
    }

    static func makeRequest(text: String, apiKey: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 8_000,                       // room for adaptive thinking + the translation
            "output_config": ["effort": "low"],        // translation needs little reasoning: fast + cheap
            "system": systemPrompt,
            "messages": [["role": "user", "content": text]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func parse(status: Int, data: Data) -> Outcome {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failed("Phản hồi từ Anthropic không đọc được (HTTP \(status)).")
        }
        guard status == 200 else {
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? ""
            return .failed(hint(for: status) + (message.isEmpty ? "" : " (\(message))"))
        }
        let stopReason = json["stop_reason"] as? String
        if stopReason == "refusal" {
            return .failed("Claude từ chối dịch đoạn này.")
        }
        // Read blocks by type: Haiku 5.5 may put `thinking` blocks before the text.
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .failed("Claude không trả về bản dịch.")
        }
        return .translated(stopReason == "max_tokens" ? text + " …" : text)
    }

    static func hint(for status: Int) -> String {
        switch status {
        case 401, 403: return "API key sai hoặc đã bị thu hồi."
        case 429: return "Gửi quá nhiều yêu cầu hoặc hết hạn mức — thử lại sau."
        case 400: return "Yêu cầu không hợp lệ."
        case 500...599: return "Máy chủ Anthropic đang bận — thử lại sau."
        default: return "Lỗi HTTP \(status)."
        }
    }
}

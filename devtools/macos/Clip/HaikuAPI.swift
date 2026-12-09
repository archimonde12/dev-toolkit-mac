import Foundation

/// Claude Haiku translation request/response (raw HTTP — there is no official Swift SDK).
/// Used by HaikuClient (Translators.swift) and the Clip tests.
enum HaikuAPI {
    static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    static let model = "claude-haiku-5-5"
    static let apiVersion = "2026-10-21"
    static let maxInputCharacters = 8_000

    /// Line that separates the translation from the term notes in Claude's reply.
    static let termsMarker = "@@TERMS@@"
    static let maxTerms = 6

    static let systemPrompt = """
    You translate English text into natural Vietnamese.
    First write the Vietnamese translation only: no quotes, no preamble.
    Keep line breaks, lists, code, URLs, numbers and proper nouns as they are.
    If part of the text is already Vietnamese or is code, leave that part unchanged.
    Then, only if the text contains idioms, phrasal verbs, jargon or uncommon words that a Vietnamese reader \
    may not understand from the translation alone, add a line containing exactly \(termsMarker) followed by \
    at most \(maxTerms) lines in the form `English term :: short explanation in Vietnamese`.
    Leave out that section entirely when nothing needs explaining.
    """

    struct Term: Equatable {
        var term: String
        var meaning: String
    }

    /// Splits Claude's reply at the last marker line. No marker → the whole reply is the translation.
    /// Lines that are not "term :: meaning" are dropped, so a stray line never ends up in the notes.
    static func splitTerms(_ reply: String) -> (translation: String, terms: [Term]) {
        let lines = reply.components(separatedBy: "\n")
        guard let i = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces) == termsMarker }) else {
            return (reply.trimmingCharacters(in: .whitespacesAndNewlines), [])
        }
        let translation = lines[..<i].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = lines[(i + 1)...].compactMap { line -> Term? in
            var l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("- ") || l.hasPrefix("• ") { l.removeFirst(2) }
            guard let r = l.range(of: "::") else { return nil }
            let term = l[..<r.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " `*\""))
            let meaning = l[r.upperBound...].trimmingCharacters(in: .whitespaces)
            return term.isEmpty || meaning.isEmpty ? nil : Term(term: term, meaning: meaning)
        }
        let fallback = lines.filter { $0.trimmingCharacters(in: .whitespaces) != termsMarker }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (translation.isEmpty ? fallback : translation,
                Array(terms.prefix(maxTerms)))
    }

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
            return .failed(L("Couldn't read the response from Anthropic (HTTP \(status)).", "Phản hồi từ Anthropic không đọc được (HTTP \(status))."))
        }
        guard status == 200 else {
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? ""
            return .failed(hint(for: status) + (message.isEmpty ? "" : " (\(message))"))
        }
        let stopReason = json["stop_reason"] as? String
        if stopReason == "refusal" {
            return .failed(L("Claude declined to translate this text.", "Claude từ chối dịch đoạn này."))
        }
        // Read blocks by type: Haiku 5.5 may put `thinking` blocks before the text.
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return .failed(L("Claude returned no translation.", "Claude không trả về bản dịch."))
        }
        return .translated(stopReason == "max_tokens" ? text + " …" : text)
    }

    static func hint(for status: Int) -> String {
        switch status {
        case 401, 403: return L("The API key is wrong or has been revoked.", "API key sai hoặc đã bị thu hồi.")
        case 429: return L("Too many requests or quota used up — try again later.", "Gửi quá nhiều yêu cầu hoặc hết hạn mức — thử lại sau.")
        case 400: return L("Invalid request.", "Yêu cầu không hợp lệ.")
        case 500...599: return L("Anthropic's server is busy — try again later.", "Máy chủ Anthropic đang bận — thử lại sau.")
        default: return L("HTTP error \(status).", "Lỗi HTTP \(status).")
        }
    }
}

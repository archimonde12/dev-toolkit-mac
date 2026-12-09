import Foundation

/// Names in the vault look like environment variables: GITHUB_TOKEN, DB_PROD_URL.
/// Pure rules, shared by the vault and its tests.
enum VaultName {
    static let maxLength = 64

    /// What the user typed → the stored name: trimmed, upper case, spaces, dots and dashes become "_".
    /// A leading "$" is dropped, so "$github-token" and "GITHUB_TOKEN" name the same entry.
    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("$") { s.removeFirst() }
        return String(s.uppercased().map { $0 == " " || $0 == "-" || $0 == "." ? "_" : $0 })
    }

    /// A-Z, 0-9 and "_", not starting with a digit, at most `maxLength` characters.
    static func isValid(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, name.count <= maxLength else { return false }
        let upper = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ_")
        let rest = upper.union(CharacterSet(charactersIn: "0123456789"))
        return upper.contains(first) && name.unicodeScalars.allSatisfy(rest.contains)
    }

    /// Why a normalized name is refused, in the words the dialog shows; nil when it is fine.
    static func problem(_ name: String) -> String? {
        if name.isEmpty { return L("No name yet.", "Chưa có tên.") }
        if name.count > maxLength { return L("The name is longer than \(maxLength) characters.", "Tên dài quá \(maxLength) ký tự.") }
        if let first = name.first, first.isNumber { return L("The name can't start with a digit.", "Tên không được bắt đầu bằng số.") }
        if !isValid(name) { return L("The name can only use letters A–Z (no accents), digits and _ (e.g. GITHUB_TOKEN).", "Tên chỉ gồm chữ A–Z không dấu, số và dấu _ (VD: GITHUB_TOKEN).") }
        return nil
    }
}

/// What kind of secret an entry is, so the list can show and filter by it.
/// Stored in the keychain item's "kind" field (kSecAttrDescription), which Keychain Access also shows.
enum VaultKind: String, CaseIterable {
    case apiKey = "api-key"
    case token
    case password
    case connection
    case privateKey = "private-key"
    case other

    var label: String {
        switch self {
        case .apiKey: "API key"
        case .token: "Token"
        case .password: L("Password", "Mật khẩu")
        case .connection: L("Connection", "Kết nối")
        case .privateKey: L("Private key", "Khoá riêng")
        case .other: L("Other", "Khác")
        }
    }

    /// Longer wording for the dialog's menu.
    var menuTitle: String {
        switch self {
        case .connection: L("Connection (database URL, DSN)", "Kết nối (URL, DSN của database)")
        case .privateKey: L("Private key, certificate (SSH, PEM)", "Khoá riêng, chứng chỉ (SSH, PEM)")
        default: label
        }
    }

    /// Best guess from an env-style name; the user can change it in the dialog.
    static func guess(_ name: String) -> VaultKind {
        let parts = Set(name.split(separator: "_").map(String.init))
        func has(_ words: String...) -> Bool { words.contains(where: parts.contains) }
        if has("PASSWORD", "PASS", "PWD", "PASSWD") { return .password }
        if has("PRIVATE", "PEM", "SSH", "CERT", "P12") { return .privateKey }
        if has("URL", "URI", "DSN", "DATABASE", "CONN", "CONNECTION") { return .connection }
        if has("TOKEN", "JWT", "PAT", "BEARER") { return .token }
        if has("KEY", "APIKEY") { return .apiKey }
        if has("SECRET") { return .token }
        return .other
    }

    /// An entry can have several kinds ("api-key,token"). Stored as ids joined by ",", in `allCases` order.
    static func encode(_ kinds: Set<VaultKind>) -> String {
        allCases.filter(kinds.contains).map(\.rawValue).joined(separator: ",")
    }

    /// The stored kinds, or the guess when the item has none (saved before kinds existed, or by another tool).
    /// Unknown ids are skipped.
    static func of(stored: String?, name: String) -> [VaultKind] {
        let ids = Set((stored ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        let kinds = allCases.filter { ids.contains($0.rawValue) }
        return kinds.isEmpty ? [guess(name)] : kinds
    }
}

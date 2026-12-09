import Foundation

/// Rough guess at what a clip is, so the menu can show a matching icon and label.
/// Pure heuristics on the text only; nothing is opened or resolved.
enum ClipKind: Equatable {
    case link, email, number, color, code, paragraph, text

    static let sampleBytes = 4096

    var label: String {
        switch self {
        case .link: return L("Link", "Liên kết")
        case .email: return "Email"
        case .number: return L("Number", "Số")
        case .color: return L("Color code", "Mã màu")
        case .code: return "Code"
        case .paragraph: return L("Paragraph", "Đoạn văn")
        case .text: return L("Text", "Văn bản")
        }
    }

    /// Only the first few KB are looked at: enough to classify, cheap for 256 KB clips.
    static func of(_ text: String) -> ClipKind {
        let sample = text.utf8.count > sampleBytes ? String(text.prefix(sampleBytes)) : text
        let trimmed = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        let lineCount = trimmed.split(whereSeparator: \.isNewline).count
        let singleWord = lineCount == 1 && !trimmed.contains(where: \.isWhitespace)

        if singleWord {
            let lower = trimmed.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
                return .link
            }
            if matches(trimmed, #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#) { return .email }
            if matches(trimmed, #"^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#) { return .color }
        }
        if lineCount == 1, trimmed.count <= 32,
           matches(trimmed, #"^[+\-]?[0-9][0-9 .,_()+\-]*[0-9%]?$"#) {
            return .number
        }
        if looksLikeCode(trimmed, lineCount: lineCount) { return .code }
        return lineCount > 1 ? .paragraph : .text
    }

    /// RGB components 0…1 of a `.color` clip (#RGB, #RRGGBB or #RRGGBBAA; alpha ignored).
    static func rgb(_ text: String) -> (red: Double, green: Double, blue: Double)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard of(trimmed) == .color else { return nil }
        var hex = String(trimmed.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard let value = UInt32(hex.prefix(6), radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    private static func looksLikeCode(_ text: String, lineCount: Int) -> Bool {
        if text.contains("{") && text.contains("}") { return true }
        if text.contains("=>") || text.contains("</") || text.contains("();") { return true }
        if text.hasPrefix("$ ") || text.hasPrefix("#!/") { return true }
        guard lineCount > 1 else { return false }
        let lines = text.split(whereSeparator: \.isNewline)
        let semicolons = lines.filter { $0.hasSuffix(";") }.count
        let indented = lines.filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") }.count
        return semicolons * 2 >= lines.count || indented * 2 >= lines.count
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

extension ClipFormat {
    /// Second line under each clip in the menu: kind · lines · characters.
    static func menuSubtitle(_ text: String, kind: ClipKind? = nil) -> String {
        let lines = text.split(whereSeparator: \.isNewline).count
        var parts = [(kind ?? ClipKind.of(text)).label]
        if lines > 1 { parts.append(L("\(lines) \(lines == 1 ? "line" : "lines")", "\(lines) dòng")) }
        parts.append(L("\(text.count) \(text.count == 1 ? "character" : "characters")", "\(text.count) ký tự"))
        return parts.joined(separator: " · ")
    }
}

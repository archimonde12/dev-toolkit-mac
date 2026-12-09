import Foundation

/// Text shaping for the menu and the bezel. Pure functions, no UI.
enum ClipFormat {
    static let menuTitleLimit = 50
    static let previewLimit = 1200

    /// One-line title: first non-blank line, whitespace collapsed, truncated.
    /// A trailing " ⏎" marks clips that have more lines.
    static func menuTitle(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
        guard let first = lines.first(where: { !$0.allSatisfy(\.isWhitespace) }) else {
            return L("(whitespace)", "(khoảng trắng)")
        }
        let collapsed = first.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var title = collapsed.count > menuTitleLimit
            ? String(collapsed.prefix(menuTitleLimit)) + "…"
            : collapsed
        if lines.count > 1 { title += " ⏎" }
        return title
    }

    /// Multi-line preview for the bezel: tabs expanded, length capped.
    static func preview(_ text: String) -> String {
        let capped = text.count > previewLimit ? String(text.prefix(previewLimit)) + "…" : text
        return capped.replacingOccurrences(of: "\t", with: "    ")
    }
}

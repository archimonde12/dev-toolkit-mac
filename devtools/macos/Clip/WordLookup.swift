import CoreServices
import Foundation

/// One English word or short phrase looked up in "Từ điển Lạc Việt", the English ↔ Vietnamese dictionary
/// that ships with macOS. Offline: nothing leaves the Mac, whichever translation engine is chosen.
struct DictEntry: Equatable {
    struct Sense: Equatable { var text: String; var example: String? }
    struct Group: Equatable { var pos: String; var senses: [Sense] }

    var head: String
    var ipa: String?
    var groups: [Group]
    var synonyms: String?

    static let maxGroups = 2
    static let maxSenses = 3

    /// Word classes as Lạc Việt writes them, longest first so "ngoại động từ" wins over "động từ".
    static let partsOfSpeech = ["ngoại động từ", "nội động từ", "trợ động từ", "động từ", "danh từ", "tính từ",
                                "phó từ", "giới từ", "liên từ", "thán từ", "đại từ", "mạo từ", "từ hạn định",
                                "số từ", "thành ngữ", "tiền tố", "hậu tố", "viết tắt"]

    /// Parses the plain text the Dictionary framework returns, e.g.
    /// "set up | ,set 'ʌp | động từ 1 yết lên; … ▸ set up a meeting thu xếp một cuộc họp 2 …".
    /// Nil when the text has no English word class: Lạc Việt also holds Vietnamese → English entries
    /// ("ran" would come back as the Vietnamese word), which must not show up as an English meaning.
    static func parse(_ raw: String) -> DictEntry? {
        var text = raw.replacingOccurrences(of: "\n", with: " ")
        var synonyms: String?
        // "từ đồng nghĩa a, b, ctừ trái nghĩa d": the tail is glued on without a space.
        if let r = text.range(of: "từ đồng nghĩa ") {
            var tail = String(text[r.upperBound...])
            if let t = tail.range(of: "từ trái nghĩa") { tail = String(tail[..<t.lowerBound]) }
            // The next block can be glued on too ("successivelyadministration"): drop words that long.
            let words = tail.split(separator: ",").map { clean(String($0)) }
                .filter { !$0.isEmpty && $0.split(separator: " ").allSatisfy { $0.count <= 16 } }
            synonyms = words.isEmpty ? nil : words.prefix(6).joined(separator: ", ")
            text = String(text[..<r.lowerBound])
        }
        let parts = text.components(separatedBy: " | ")
        let head = clean(parts.count >= 3 ? parts[0] : "")
        let ipa = parts.count >= 3 ? clean(parts[1]) : nil
        let body = parts.count >= 3 ? parts[2...].joined(separator: " | ") : text

        // Cut the body at every word class; text before the first one (head word, "Cách viết khác …") is dropped.
        var marks: [(Range<String.Index>, String)] = []
        var searchFrom = body.startIndex
        while searchFrom < body.endIndex {
            var best: (Range<String.Index>, String)?
            for pos in partsOfSpeech {
                guard let r = body.range(of: pos, range: searchFrom..<body.endIndex) else { continue }
                // A word class starts a group only at a word boundary and right before a sense number or a gloss.
                let before = r.lowerBound == body.startIndex || body[body.index(before: r.lowerBound)] == " "
                let after = r.upperBound == body.endIndex || body[r.upperBound] == " "
                guard before && after else { continue }
                if best == nil || r.lowerBound < best!.0.lowerBound
                    || (r.lowerBound == best!.0.lowerBound && pos.count > best!.1.count) { best = (r, pos) }
            }
            guard let found = best else { break }
            marks.append(found)
            searchFrom = found.0.upperBound
        }
        guard !marks.isEmpty else { return nil }
        let headFromBody = parts.count >= 3 ? head : clean(String(body[..<marks[0].0.lowerBound]))

        var groups: [Group] = []
        for (i, mark) in marks.enumerated() {
            let end = i + 1 < marks.count ? marks[i + 1].0.lowerBound : body.endIndex
            let chunk = String(body[mark.0.upperBound..<end])
            let senses = splitSenses(chunk)
            guard !senses.isEmpty else { continue }
            // "động từ … ngoại động từ …" within a phrase: keep the first meanings of each class.
            groups.append(Group(pos: mark.1, senses: Array(senses.prefix(maxSenses))))
            if groups.count == maxGroups { break }
        }
        guard !groups.isEmpty, !headFromBody.isEmpty else { return nil }
        return DictEntry(head: headFromBody, ipa: (ipa?.isEmpty ?? true) ? nil : ipa, groups: groups, synonyms: synonyms)
    }

    /// "1 bỏ; từ bỏ ▸ ex ▸ ex 2 ngưng" → senses with their first example. A chunk without numbers is one sense.
    static func splitSenses(_ chunk: String) -> [Sense] {
        let words = chunk.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var raw: [[String]] = [[]]
        var expected = 1
        for w in words {
            if w == String(expected) {          // "1", "2", … in order: the next sense starts
                if !raw[raw.count - 1].isEmpty { raw.append([]) }
                expected += 1
            } else {
                raw[raw.count - 1].append(w)
            }
        }
        return raw.compactMap { tokens -> Sense? in
            let joined = tokens.joined(separator: " ")
            let pieces = joined.components(separatedBy: "▸").map(clean)
            guard let gloss = pieces.first, !gloss.isEmpty else { return nil }
            let example = pieces.dropFirst().first { !$0.isEmpty }
            return Sense(text: gloss, example: example)
        }
    }

    private static func clean(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

enum WordLookup {
    /// Only short selections are looked up: one to three words, letters only.
    static func isLookupCandidate(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2, t.count <= 40 else { return false }
        let words = t.split(whereSeparator: \.isWhitespace)
        guard (1...3).contains(words.count) else { return false }
        return t.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) || " -'’".unicodeScalars.contains($0) }
            && t.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) }
    }

    /// The private DictionaryServices calls that open one dictionary by name (the public API only reads the
    /// default set, which on this Mac answers with a thesaurus). Missing symbols → no lookup, never a crash.
    private typealias CopyAvailable = @convention(c) () -> Unmanaged<CFSet>?
    private typealias GetName = @convention(c) (AnyObject) -> Unmanaged<CFString>?

    private static let dictionary: DCSDictionary? = {
        guard let h = dlopen(nil, RTLD_NOW),
              let a = dlsym(h, "DCSCopyAvailableDictionaries"), let n = dlsym(h, "DCSDictionaryGetName") else { return nil }
        let available = unsafeBitCast(a, to: CopyAvailable.self), name = unsafeBitCast(n, to: GetName.self)
        guard let set = available()?.takeRetainedValue() as? Set<AnyHashable> else { return nil }
        for d in set {
            let title = name(d as AnyObject)?.takeUnretainedValue() as String? ?? ""
            if title.range(of: "Lạc Việt", options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                return (d as AnyObject) as! DCSDictionary
            }
        }
        return nil
    }()

    static var available: Bool { dictionary != nil }

    static func lookup(_ text: String) -> DictEntry? {
        guard isLookupCandidate(text), let dictionary else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for candidate in [t, t.lowercased()] {
            let range = CFRange(location: 0, length: (candidate as NSString).length)
            if let raw = DCSCopyTextDefinition(dictionary, candidate as CFString, range)?.takeRetainedValue() as String?,
               let entry = DictEntry.parse(raw) { return entry }
        }
        return nil
    }
}

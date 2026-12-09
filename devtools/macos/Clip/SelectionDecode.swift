import Foundation

/// A machine value found in selected text, turned into readable rows.
struct Decoded: Equatable {
    struct Row: Equatable {
        var label: String
        var value: String
    }
    var kind: String      // shown in the panel header, e.g. "Timestamp (giây)"
    var rows: [Row]
    var copy: String      // what ↩ / ⌘C copies
    var copyLabel: String // "giờ địa phương", "payload"…
}

/// Recognises timestamps, Mongo ObjectIds, JWTs, JSON, Base64 and percent-encoding in a selection.
/// The translate hotkey (⌃⇧T T) shows these rows instead of a translation: a timestamp has nothing to translate.
/// Pure and offline; the checks are strict so ordinary words and numbers still go to translation.
enum SelectionDecode {
    static func decode(_ raw: String, now: Date = Date(), zone: TimeZone = .current) -> Decoded? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.utf8.count <= 200_000 else { return nil }
        let f = Formats(now: now, zone: zone)
        return objectId(s, f) ?? timestamp(s, f) ?? jwt(s, f) ?? json(s) ?? base64(s) ?? percent(s)
    }

    // MARK: Timestamp

    private static func timestamp(_ s: String, _ f: Formats) -> Decoded? {
        // Real timestamps never start with 0; 0912… is a phone number.
        guard s.range(of: #"^[1-9]\d{8,19}$"#, options: .regularExpression) != nil, let n = Double(s) else { return nil }
        let digits = s.count
        let (seconds, unit): (Double, String) =
            digits <= 11 ? (n, "giây") : digits <= 14 ? (n / 1e3, "mili-giây") : digits <= 17 ? (n / 1e6, "micro-giây") : (n / 1e9, "nano-giây")
        let date = Date(timeIntervalSince1970: seconds)
        guard (1990...2100).contains(f.year(date)) else { return nil } // a phone or order number is not a time
        return Decoded(kind: "Timestamp (\(unit))", rows: f.timeRows(date) + [.init(label: "Unix giây", value: String(Int(seconds.rounded(.down))))],
                       copy: f.local(date), copyLabel: "giờ địa phương")
    }

    // MARK: Mongo ObjectId

    private static func objectId(_ s: String, _ f: Formats) -> Decoded? {
        guard let m = s.range(of: #"^(?:ObjectId\(\s*["']?)?[0-9a-fA-F]{24}(?:["']?\s*\))?$"#, options: .regularExpression),
              m == s.startIndex..<s.endIndex,
              let hex = s.range(of: #"[0-9a-fA-F]{24}"#, options: .regularExpression).map({ String(s[$0]) }),
              let secs = UInt32(hex.prefix(8), radix: 16) else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(secs))
        return Decoded(kind: "Mongo ObjectId", rows: [.init(label: "ObjectId", value: hex.lowercased())] + f.timeRows(date),
                       copy: f.local(date), copyLabel: "thời điểm tạo")
    }

    // MARK: JWT

    static let timeClaims: Set<String> = ["exp", "nbf", "iat", "auth_time", "updated_at"]
    static let claimNames = ["iss": "Bên phát hành", "sub": "Chủ thể", "aud": "Người nhận", "exp": "Hết hạn", "nbf": "Hiệu lực từ",
                             "iat": "Phát hành lúc", "jti": "Mã token", "scope": "Phạm vi", "sid": "Mã phiên"]

    private static func jwt(_ s: String, _ f: Formats) -> Decoded? {
        let token = s.replacingOccurrences(of: #"^Bearer\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        guard token.range(of: #"^eyJ[\w-]*\.[\w-]*\.[\w-]*$"#, options: .regularExpression) != nil else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard let head = base64URLData(parts[0]).flatMap(jsonObject) as? [String: Any],
              let bodyData = base64URLData(parts[1]), let body = jsonObject(bodyData) as? [String: Any] else { return nil }
        var rows: [Decoded.Row] = []
        if let exp = body["exp"] as? Double {
            let d = Date(timeIntervalSince1970: exp)
            rows.append(.init(label: "Trạng thái", value: d < f.now ? "Đã hết hạn, \(f.relative(d))" : "Còn hạn, hết hạn \(f.relative(d))"))
        } else {
            rows.append(.init(label: "Trạng thái", value: "Không có hạn"))
        }
        rows.append(.init(label: "Thuật toán", value: [head["alg"], head["typ"]].compactMap { $0 as? String }.joined(separator: " · ")))
        for key in body.keys.sorted() {
            let v = body[key]!
            var value = v is String ? v as! String : pretty(v, compact: true)
            if timeClaims.contains(key), let t = v as? Double {
                let d = Date(timeIntervalSince1970: t)
                value = "\(f.local(d)) (\(f.relative(d)))"
            }
            rows.append(.init(label: claimNames[key].map { "\(key) · \($0)" } ?? key, value: value))
        }
        let payload = pretty(body, compact: false)
        return Decoded(kind: "JWT", rows: rows, copy: payload, copyLabel: "payload")
    }

    // MARK: JSON

    private static func json(_ s: String) -> Decoded? {
        guard let first = s.first, first == "{" || first == "[",
              let v = jsonObject(Data(s.utf8)) else { return nil }
        let count = (v as? [String: Any]).map { "\($0.count) khoá" } ?? (v as? [Any]).map { "\($0.count) phần tử" } ?? ""
        let text = pretty(v, compact: false)
        return Decoded(kind: "JSON · \(count)", rows: [.init(label: "Đã định dạng, khoá xếp A–Z", value: text)],
                       copy: text, copyLabel: "JSON đã định dạng")
    }

    // MARK: Base64

    private static func base64(_ s: String) -> Decoded? {
        let compact = s.filter { !$0.isWhitespace }
        guard compact.count >= 8, compact.count % 4 != 1,
              compact.range(of: #"^[A-Za-z0-9+/_-]+={0,2}$"#, options: .regularExpression) != nil,
              compact.contains(where: { $0.isNumber || $0 == "=" || $0 == "+" || $0 == "/" }) || compact.count >= 16,
              let data = base64URLData(compact), let text = String(data: data, encoding: .utf8), readable(text) else { return nil }
        if let v = jsonObject(data) {
            let p = pretty(v, compact: false)
            return Decoded(kind: "Base64 · JSON", rows: [.init(label: "Đã giải mã, khoá xếp A–Z", value: p)], copy: p, copyLabel: "JSON")
        }
        return Decoded(kind: "Base64", rows: [.init(label: "Đã giải mã (\(data.count) byte)", value: text)], copy: text, copyLabel: "văn bản")
    }

    // MARK: Percent-encoding

    private static func percent(_ s: String) -> Decoded? {
        guard s.range(of: "%[0-9A-Fa-f]{2}", options: .regularExpression) != nil,
              let out = s.replacingOccurrences(of: "+", with: " ").removingPercentEncoding, out != s else { return nil }
        return Decoded(kind: "Mã hoá URL", rows: [.init(label: "Đã giải mã", value: out)], copy: out, copyLabel: "văn bản")
    }

    // MARK: Helpers

    static func base64URLData(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        guard t.count % 4 != 1 else { return nil }
        t += String(repeating: "=", count: (4 - t.count % 4) % 4)
        return Data(base64Encoded: t)
    }

    private static func jsonObject(_ d: Data) -> Any? {
        guard let v = try? JSONSerialization.jsonObject(with: d), v is [String: Any] || v is [Any] else { return nil }
        return v
    }

    private static func pretty(_ v: Any, compact: Bool) -> String {
        guard JSONSerialization.isValidJSONObject(v),
              let d = try? JSONSerialization.data(withJSONObject: v, options: compact ? [.sortedKeys, .withoutEscapingSlashes]
                                                                                       : [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "\(v)" }
        return s
    }

    /// Decoded bytes count as text only when they read as text: no control characters beyond tab and newlines.
    private static func readable(_ t: String) -> Bool {
        guard !t.isEmpty else { return false }
        let bad = t.unicodeScalars.filter { $0.value < 0x20 && !"\t\n\r".unicodeScalars.contains($0) || $0 == "\u{FFFD}" }
        return bad.isEmpty
    }

    struct Formats {
        let now: Date
        let zone: TimeZone

        func year(_ d: Date) -> Int { Calendar(identifier: .gregorian).dateComponents(in: zone, from: d).year ?? 0 }

        private func string(_ d: Date, _ format: String, _ z: TimeZone) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "vi_VN")
            f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = z
            f.dateFormat = format
            return f.string(from: d)
        }

        func local(_ d: Date) -> String { string(d, "yyyy-MM-dd HH:mm:ss xxx", zone) }

        func timeRows(_ d: Date) -> [Decoded.Row] {
            let utc = TimeZone(identifier: "UTC")!
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return [
                .init(label: "Giờ của bạn, \(zone.identifier)", value: "\(local(d)), \(string(d, "EEEE", zone))"),
                .init(label: "UTC", value: string(d, "yyyy-MM-dd HH:mm:ss", utc)),
                .init(label: "Tương đối", value: relative(d)),
                .init(label: "ISO 8601", value: iso.string(from: d)),
            ]
        }

        func relative(_ d: Date) -> String {
            let diff = d.timeIntervalSince(now), a = abs(diff)
            if a < 5 { return "vừa xong" }
            let units: [(String, Double)] = [("năm", 31_557_600), ("tháng", 2_629_800), ("ngày", 86_400), ("giờ", 3_600), ("phút", 60), ("giây", 1)]
            let (name, size) = units.first { a >= $0.1 }!
            let w = "\(Int(a / size)) \(name)"
            return diff < 0 ? "\(w) trước" : "sau \(w)"
        }
    }
}

import Foundation

/// Details of a listening process beyond what lsof gives (filled by Ports.list()).
struct ProcessInfoRow {
    var ppid: Int32 = 0
    var uptime: Int?          // seconds since it started
    var cpu: Double?
    var rssKB: Int?
    var service: String?      // launchd label when launchd runs it (not an app's "application.…" label)
    var app: String?          // the app it belongs to or was started from (Terminal, Cursor, Docker…)
    var chain: [String] = []  // parent names, nearest first, ending in "launchd"
    var connections = 0       // clients connected to this port right now
    var repo: String?
    var branch: String?
}

/// What the advice is decided on. Kept apart from the lookups so the rules can be tested without a live system.
struct PortFacts {
    var port: Int
    var name: String
    var local: Bool
    var system: Bool
    var dev: Bool
    var service: String?
    var orphan: Bool          // parent is launchd but launchd does not manage it: the terminal that started it is gone
    var cwdMissing: Bool
    var uptime: Int?
    var connections: Int
    var app: String?
}

/// Keep / consider / should close, with the reasons shown to the user and what stopping would do.
/// Advice only: nothing is stopped without the user's two clicks. Rules:
/// - macOS parts and launchd services are never "should close" (launchd starts a service again).
/// - Zero connections is one sample: HTTP connections are short-lived, so it never decides "should close" alone.
///   "Should close" needs hard evidence: its folder was deleted, or nothing holds it any more and it is old and idle.
enum PortAdvice {
    enum Level: String { case keep, review, close }

    struct Advice: Equatable {
        var level: Level
        var reasons: [String]
        var ifStopped: String
        var stoppable: Bool
    }

    static let day = 86_400

    static func assess(_ f: PortFacts) -> Advice {
        let lan = "Mở ra cả mạng: máy khác cùng Wi-Fi kết nối được."
        if f.system {
            if f.name == "ControlCenter" && [5000, 7000].contains(f.port) {
                return Advice(level: f.local ? .keep : .review,
                              reasons: ["Bộ thu AirPlay của macOS (nhận màn hình, nhạc từ iPhone, máy khác)."] + (f.local ? [] : [lan]),
                              ifStopped: "Không dừng được từ đây. Không dùng AirPlay tới máy này thì tắt trong Cài đặt › Cài đặt chung › AirDrop & Handoff › Bộ thu AirPlay.",
                              stoppable: false)
            }
            return Advice(level: .keep, reasons: ["Thành phần của macOS."],
                          ifStopped: "macOS cần nó, không dừng từ đây.", stoppable: false)
        }
        if let service = f.service {
            var reasons = ["Dịch vụ nền do launchd chạy (\(service))."]
            if !f.local { reasons.append(lan) }
            return Advice(level: f.local ? .keep : .review, reasons: reasons,
                          ifStopped: "launchd sẽ bật lại ngay, nên dừng chỉ như khởi động lại. Muốn tắt hẳn thì gỡ agent \(service).",
                          stoppable: true)
        }
        if !f.dev {
            let app = f.app ?? f.name
            var reasons = ["Cổng của app \(app)."]
            let exposed = !f.local && f.port < 49152
            if exposed { reasons.append(lan) }
            return Advice(level: exposed ? .review : .keep, reasons: reasons,
                          ifStopped: "\(app) có thể báo lỗi hoặc mở lại cổng. Thoát \(app) thì cổng đóng theo.",
                          stoppable: true)
        }

        // A dev server started from a folder in your home.
        // index.html (PV_FLAG) matches these sentences to emphasize the deciding ones: change both together.
        var reasons: [String] = []
        let idle = f.connections == 0
        let age = f.uptime ?? 0
        if f.cwdMissing { reasons.append("Thư mục chạy server đã bị xoá.") }
        if f.orphan { reasons.append("Không còn terminal hay app nào giữ nó: cửa sổ khởi động đã đóng.") }
        if let up = f.uptime { reasons.append(age < 3600 ? "Vừa khởi động \(duration(up)) trước." : "Đã chạy \(duration(up)).") }
        reasons.append(idle ? "Không có kết nối nào lúc này." : "Đang có \(f.connections) kết nối tới.")
        if !f.local { reasons.append(lan + " Không cần thì chạy lại với host 127.0.0.1.") }

        let level: Level
        if f.cwdMissing || (f.orphan && idle && age >= day) { level = .close }
        else if !f.local || f.orphan || (idle && age >= day) { level = .review }
        else { level = .keep }
        return Advice(level: level, reasons: reasons,
                      ifStopped: "Server dừng, cổng \(f.port) trống. Chạy lại lệnh trong thư mục đó để bật lại; thứ server chỉ giữ trong bộ nhớ sẽ mất.",
                      stoppable: true)
    }

    /// 2 ngày 3 giờ · 5 giờ 10 phút · 12 phút · 40 giây
    static func duration(_ s: Int) -> String {
        let d = s / day, h = s % day / 3600, m = s % 3600 / 60
        if d > 0 { return h > 0 ? "\(d) ngày \(h) giờ" : "\(d) ngày" }
        if h > 0 { return m > 0 ? "\(h) giờ \(m) phút" : "\(h) giờ" }
        if m > 0 { return "\(m) phút" }
        return "\(s) giây"
    }

    /// ps "etime": [[dd-]hh:]mm:ss → seconds.
    static func seconds(fromElapsed s: String) -> Int? {
        var days = 0, rest = Substring(s)
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Int(rest[..<dash]) else { return nil }
            days = d; rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { return nil }
        let n = parts.map { $0! }
        let secs = n.count == 3 ? n[0] * 3600 + n[1] * 60 + n[2] : n[0] * 60 + n[1]
        return days * day + secs
    }
}

import Foundation

// Tests for the open-ports advice (Tools/PortAdvice.swift): pure rules, no live system.

var failures = 0, checks = 0
Lang.override = .vi   // the assertions below are the Vietnamese text; English is covered at the end
func check(_ c: @autoclosure () -> Bool, _ m: String, line: Int = #line) {
    checks += 1
    if !c() { failures += 1; print("FAIL (line \(line)): \(m)") }
}

func facts(port: Int = 3000, name: String = "node", local: Bool = true, system: Bool = false, dev: Bool = true,
           service: String? = nil, orphan: Bool = false, cwdMissing: Bool = false, uptime: Int? = 600,
           connections: Int = 0, app: String? = nil) -> PortFacts {
    PortFacts(port: port, name: name, local: local, system: system, dev: dev, service: service, orphan: orphan,
              cwdMissing: cwdMissing, uptime: uptime, connections: connections, app: app)
}
let day = PortAdvice.day

check(PortAdvice.seconds(fromElapsed: "15:06") == 906, "mm:ss")
check(PortAdvice.seconds(fromElapsed: "04:05:06") == 4 * 3600 + 5 * 60 + 6, "hh:mm:ss")
check(PortAdvice.seconds(fromElapsed: "01-23:26:49") == day + 23 * 3600 + 26 * 60 + 49, "dd-hh:mm:ss")
check(PortAdvice.seconds(fromElapsed: "x") == nil && PortAdvice.seconds(fromElapsed: "") == nil, "garbage")
check(PortAdvice.duration(2 * day + 3 * 3600) == "2 ngày 3 giờ", "duration days")
check(PortAdvice.duration(720) == "12 phút" && PortAdvice.duration(40) == "40 giây", "duration short")

// NOW-like row: a launchd agent running node on 127.0.0.1:4400, idle and old → never "close".
let now = PortAdvice.assess(facts(port: 4400, service: "io.github.archi-ai-labs.now-dash", orphan: false, uptime: 10 * day))
check(now.level == .keep, "launchd service kept: \(now)")
check(now.ifStopped.contains("launchd sẽ bật lại"), "says launchd restarts it")
let exposedService = PortAdvice.assess(facts(port: 4400, local: false, service: "x.y", uptime: 10 * day))
check(exposedService.level == .review, "LAN service only reviewed, never close")

// macOS parts.
let airplay = PortAdvice.assess(facts(port: 7000, name: "ControlCenter", local: false, system: true, dev: false))
check(airplay.level == .review && !airplay.stoppable && airplay.ifStopped.contains("Bộ thu AirPlay"), "AirPlay: how to turn off")
check(PortAdvice.assess(facts(port: 49200, name: "rapportd", system: true, dev: false)).level == .keep, "system kept")

// Apps.
check(PortAdvice.assess(facts(port: 51000, name: "Cursor Helper", dev: false, app: "Cursor")).level == .keep, "app on high port kept")
check(PortAdvice.assess(facts(port: 5433, local: false, dev: false, app: "Docker")).level == .review, "app open to LAN reviewed")

// Dev servers.
check(PortAdvice.assess(facts(uptime: 600)).level == .keep, "fresh idle dev server kept")
check(PortAdvice.assess(facts(uptime: 5 * day, connections: 2)).level == .keep, "old but used: kept")
check(PortAdvice.assess(facts(uptime: 2 * day)).level == .review, "idle for 2 days: review")
check(PortAdvice.assess(facts(uptime: 30 * day)).level == .review, "old and idle right now is not enough to close")
check(PortAdvice.assess(facts(orphan: true, uptime: 2 * day)).level == .close, "orphan idle a day: close")
check(PortAdvice.assess(facts(orphan: true, uptime: 600)).level == .review, "fresh orphan: review")
check(PortAdvice.assess(facts(cwdMissing: true, uptime: 60, connections: 3)).level == .close, "deleted folder: close")
let lanDev = PortAdvice.assess(facts(port: 3100, local: false, uptime: 2 * day, connections: 1))
check(lanDev.level == .review && lanDev.reasons.contains { $0.hasPrefix("Mở ra cả mạng") }, "LAN dev server reviewed with reason")
check(PortAdvice.assess(facts(uptime: nil)).level == .keep, "unknown age: no guess")
check(PortAdvice.assess(facts(uptime: 4 * day)).reasons.contains("Không có kết nối nào lúc này."), "idle is stated")

// English text.
Lang.override = .en
check(PortAdvice.duration(2 * day + 3 * 3600) == "2 days 3 h" && PortAdvice.duration(720) == "12 min" && PortAdvice.duration(40) == "40 s", "English duration")
check(PortAdvice.assess(facts(uptime: nil)).reasons.contains("No connections right now."), "English reasons")
check(PortAdvice.assess(facts(port: 4400, service: "x.y", uptime: 10 * day)).ifStopped.contains("launchd will start it again"), "English ifStopped")
Lang.override = .vi

print(failures == 0 ? "OK — \(checks) port checks passed" : "\(failures)/\(checks) port checks FAILED")
exit(failures == 0 ? 0 : 1)

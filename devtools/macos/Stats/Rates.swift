import Foundation

// Pure helpers for the network and disk readings (no OS calls → covered by Tests/main.swift).

enum Rate {
    /// Bytes per second between two cumulative counter readings.
    /// 0 when no time passed or the counter went backwards (interface reset, sleep, new primary interface).
    static func perSecond(from old: UInt64, to new: UInt64, seconds: Double) -> Double {
        guard seconds > 0, new >= old else { return 0 }
        return Double(new - old) / seconds
    }
}

/// Wi-Fi signal quality from RSSI (dBm), using the usual thresholds.
enum Signal: String, Equatable {
    case excellent = "Excellent", good = "Good", fair = "Fair", weak = "Weak", poor = "Poor"

    static func of(rssi: Int) -> Signal {
        switch rssi {
        case (-60)...: return .excellent
        case (-67)...: return .good
        case (-75)...: return .fair
        case (-82)...: return .weak
        default: return .poor
        }
    }

    /// 0…4 bars for the signal icon.
    var bars: Int {
        switch self { case .excellent: 4; case .good: 3; case .fair: 2; case .weak: 1; case .poor: 0 }
    }
}

extension Fmt {
    /// "512 B/s", "12.3 KB/s", "1.2 MB/s" (1000-based like Activity Monitor's network tab).
    static func rate(_ bytesPerSecond: Double) -> String {
        "\(bytes(bytesPerSecond))/s"
    }

    /// "512 B", "12.3 KB", "1.2 MB", "3.5 TB" (1000-based like Finder).
    static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = max(value, 0), i = 0
        while v >= 1000 && i < units.count - 1 { v /= 1000; i += 1 }
        return i == 0 ? "\(Int(v.rounded())) B" : String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, units[i])
    }
}

/// IPv4 address in 100.64.0.0/10 (carrier-grade NAT range, used by Tailscale).
func isCGNAT(_ ip: String) -> Bool {
    let p = ip.split(separator: ".").compactMap { Int($0) }
    return p.count == 4 && p[0] == 100 && (64...127).contains(p[1])
}

/// Form factor for the System tab drawing, from the marketing name ("Mac mini (2023)")
/// or, when that is missing, the model identifier ("Macmini9,1"). Newer identifiers such as
/// "Mac14,3" say nothing about the form factor: those give "" and the page falls back to
/// "has a battery → laptop, otherwise desktop".
func machineKind(name: String, model: String) -> String {
    let s = (name.isEmpty ? model : name).lowercased()
    if s.contains("macbook") { return "laptop" }
    if s.contains("mac mini") || s.hasPrefix("macmini") { return "mini" }
    if s.contains("mac studio") { return "studio" }
    if s.contains("imac") { return "imac" }
    if s.contains("mac pro") || s.hasPrefix("macpro") { return "pro" }
    return ""
}

/// Wi-Fi band from the channel number (2.4 GHz: 1–14; 5 GHz: 32–177; 6 GHz is reported separately).
func band(channel: Int, is6GHz: Bool = false) -> String {
    if is6GHz { return "6 GHz" }
    return (1...14).contains(channel) ? "2.4 GHz" : "5 GHz"
}

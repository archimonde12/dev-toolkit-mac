import AppKit

// `MiniStats --print`: take one reading, print it, exit (used to check the sandboxed build).
if CommandLine.arguments.contains("--print") {
    let first = Sampler.cpuTicks()
    Thread.sleep(forTimeInterval: 1)
    let second = Sampler.cpuTicks()
    if let a = first, let b = second, let cpu = CPUUsage.between(a, b) {
        print("CPU \(Fmt.percent(cpu.total)) (user \(Fmt.percent(cpu.user)), system \(Fmt.percent(cpu.system)))")
    } else {
        print("CPU unreadable")
    }
    if let m = Sampler.memory() {
        print("RAM \(Fmt.gb(m.used)) / \(Fmt.gb(m.total)) (\(Fmt.percent(m.usedPercent))) app \(Fmt.gb(m.app)) wired \(Fmt.gb(m.wired)) compressed \(Fmt.gb(m.compressed)) cached \(Fmt.gb(m.cached))")
    } else {
        print("RAM unreadable")
    }
    print("HOME \(NSHomeDirectory())")
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
app.run()

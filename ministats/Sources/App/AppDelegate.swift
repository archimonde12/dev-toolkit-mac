import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let interval: TimeInterval = 2
    private static let warnPercent: Double = 90

    private var statusItem: NSStatusItem!
    private var timer: Timer?
    private var lastTicks: CPUTicks?
    private var cpu: CPUUsage?
    private var memory: MemoryInfo?

    private var cpuHistory = History(capacity: 60) // 2 minutes at 2 s
    private let dashboard = DashboardView()
    private let loginItem = NSMenuItem(title: "Mở cùng macOS", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: StatusImage.size.width + 6)
        statusItem.button?.imagePosition = .imageOnly
        statusItem.button?.toolTip = "MiniStats"
        buildMenu()

        lastTicks = Sampler.cpuTicks()
        refresh()
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common) // keeps updating while the menu is open
        self.timer = timer
    }

    // MARK: Sampling

    private func refresh() {
        if let now = Sampler.cpuTicks() {
            if let last = lastTicks, let usage = CPUUsage.between(last, now) {
                cpu = usage
                cpuHistory.append(usage.total)
            }
            lastTicks = now
        }
        memory = Sampler.memory()
        updateTitle()
        updateDashboard()
    }

    private func updateTitle() {
        let cpuText = cpu.map { Fmt.percent($0.total) } ?? "–"
        let ramText = memory.map { Fmt.percent($0.usedPercent) } ?? "–"

        statusItem.button?.image = StatusImage.make(
            cpu: cpuText, cpuHot: (cpu?.total ?? 0) >= Self.warnPercent,
            ram: ramText, ramHot: (memory?.usedPercent ?? 0) >= Self.warnPercent)
        statusItem.button?.toolTip = "CPU \(cpuText) · RAM \(ramText)"
    }

    // MARK: Menu

    private func buildMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let dashboardItem = NSMenuItem()
        dashboardItem.view = dashboard
        dashboardItem.isEnabled = false
        menu.addItem(dashboardItem)
        menu.addItem(.separator())
        menu.addItem(item("Mở Activity Monitor", #selector(openActivityMonitor), symbol: "waveform.path.ecg"))
        loginItem.action = #selector(toggleLaunchAtLogin)
        loginItem.target = self
        loginItem.image = symbolImage("power.circle")
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = item("Thoát MiniStats", #selector(quit), symbol: "xmark.circle")
        quit.keyEquivalent = "q"
        menu.addItem(quit)
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        updateDashboard()
    }

    private func updateDashboard() {
        dashboard.cpu = cpu
        dashboard.cpuHistory = cpuHistory.values
        dashboard.memory = memory
    }

    private func item(_ title: String, _ selector: Selector, symbol: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        item.image = symbolImage(symbol)
        return item
    }

    private func symbolImage(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    @objc private func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Không đổi được “Mở cùng macOS”"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

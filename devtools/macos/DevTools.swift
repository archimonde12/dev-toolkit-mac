// Dev Tools menu bar app: shows index.html in a popover under a menu bar icon.
// No browser needed. Global hotkey: Control+Option+T.
// Also shows CPU/RAM next to the icon (merged from MiniStats), a System tab in the panel (CPU, memory,
// network, disk) and a CPU/RAM dashboard on right-click.
import AppKit
import SystemConfiguration
import WebKit
import Carbon.HIToolbox
import ServiceManagement

final class ClipBridge: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        let pb = NSPasteboard.general
        if let body = m.body as? [String: Any], let text = body["write"] as? String {
            pb.clearContents(); pb.setString(text, forType: .string); replyHandler(true, nil)
        } else {
            replyHandler(pb.string(forType: .string) ?? "", nil)
        }
    }
}

/// Page → app messages from the System tab.
final class SysBridge: NSObject, WKScriptMessageHandler {
    var onOpen: () -> Void = {}
    var onPublicIP: () -> Void = {}
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        switch m.body as? String {
        case "activityMonitor": onOpen()
        case "publicIP": onPublicIP()
        default: break
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, WKNavigationDelegate {
    let selfTest = CommandLine.arguments.contains("--selftest")
    var item: NSStatusItem!
    let popover = NSPopover()
    var web: WKWebView!
    var hotKey: EventHotKeyRef?
    let clip = ClipBridge()
    let sys = SysBridge()

    // CPU/RAM (Stats/*.swift). Sampled every `statsInterval` (1/2/5 s, Scan Speed menu, default 2 s);
    // the timer runs in .common mode so the dashboard keeps updating while the right-click menu is open.
    static let statsIntervalKey = "statsInterval"
    static let statsIntervals: [TimeInterval] = [1, 2, 5]
    var statsInterval: TimeInterval {
        get { let v = UserDefaults.standard.double(forKey: Self.statsIntervalKey); return Self.statsIntervals.contains(v) ? v : 2 }
        set { UserDefaults.standard.set(newValue, forKey: Self.statsIntervalKey) }
    }
    // Network, Wi-Fi, disk and per-core loads only feed the panel and the right-click menu. While the panel is
    // closed they are read every `closedEvery` seconds instead (0 = every refresh, -1 = not at all; default 10 s),
    // and read fresh the moment the panel or the menu opens.
    static let closedEveryKey = "closedNetDiskEvery"
    static let closedChoices: [(TimeInterval, String)] = [(0, "Every Refresh"), (10, "Every 10 s"), (30, "Every 30 s"), (-1, "Only When Open")]
    var closedEvery: TimeInterval {
        get { (UserDefaults.standard.object(forKey: Self.closedEveryKey) as? Double).flatMap { v in Self.closedChoices.contains { $0.0 == v } ? v : nil } ?? 10 }
        set { UserDefaults.standard.set(newValue, forKey: Self.closedEveryKey) }
    }
    static let showStatsKey = "showStatsInMenuBar"
    var showStats: Bool {
        get { UserDefaults.standard.object(forKey: Self.showStatsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.showStatsKey) }
    }
    var statsTimer: Timer?
    var lastTicks: CPUTicks?
    var cpu: CPUUsage?
    var memory: MemoryInfo?
    var cpuHistory = History(capacity: 60) // 2 minutes at 2 s
    let dashboard = DashboardView()

    // Network + disk (Stats/SystemSampler.swift), sampled on the same timer (see closedEvery).
    var net: NetInfo?
    var disk: DiskInfo?
    var smart: String?
    var lastSampleTime: TimeInterval = 0
    var lastNetBytes: (iface: String, rx: UInt64, tx: UInt64)?
    var lastDiskBytes: (read: UInt64, written: UInt64)?
    var rxRate = 0.0, txRate = 0.0, readRate = 0.0, writeRate = 0.0
    var rxHist: [Double] = [], txHist: [Double] = [], readHist: [Double] = [], writeHist: [Double] = []
    var lastSmartCheck: TimeInterval = -.infinity
    var lastCoreTicks: [(busy: UInt64, total: UInt64)]?
    var coreLoads: [Double] = []
    lazy var dashboardItem: NSMenuItem = {
        let i = NSMenuItem(); i.view = dashboard; i.isEnabled = false; return i
    }()

    func applicationWillFinishLaunching(_ n: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMainMenu()

        // Replace navigator.clipboard with a native bridge (file:// pages have limited clipboard access in WebKit).
        let ucc = WKUserContentController()
        ucc.addScriptMessageHandler(clip, contentWorld: .page, name: "clip")
        sys.onOpen = { [weak self] in self?.popover.performClose(nil); self?.openActivityMonitor() }
        sys.onPublicIP = { [weak self] in self?.lookUpPublicIP() }
        ucc.add(sys, name: "sys")
        ucc.addUserScript(WKUserScript(source: """
          Object.defineProperty(navigator, 'clipboard', { configurable: true, value: {
            writeText: t => window.webkit.messageHandlers.clip.postMessage({ write: String(t) }),
            readText: () => window.webkit.messageHandlers.clip.postMessage({ read: true })
          }});
          """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = ucc
        cfg.websiteDataStore = .default()

        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 880, height: 600), configuration: cfg)
        let html = Bundle.main.url(forResource: "index", withExtension: "html")!
        web.navigationDelegate = self
        web.loadFileURL(html, allowingReadAccessTo: html.deletingLastPathComponent())

        let vc = NSViewController(); vc.view = web
        popover.contentViewController = vc
        popover.contentSize = web.frame.size
        popover.behavior = .transient
        popover.animates = false

        item = NSStatusBar.system.statusItem(withLength: StatusImage.width(showStats: showStats) + 6)
        if let b = item.button {
            b.imagePosition = .imageOnly
            b.target = self
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        registerHotKey()
        startStats()
    }

    // MARK: CPU / RAM

    func startStats() {
        lastTicks = Sampler.cpuTicks()
        refreshStats()
        restartStatsTimer()
    }

    func restartStatsTimer() {
        statsTimer?.invalidate()
        let t = Timer(timeInterval: statsInterval, repeats: true) { [weak self] _ in self?.refreshStats() }
        t.tolerance = statsInterval / 4
        RunLoop.main.add(t, forMode: .common)
        statsTimer = t
    }

    /// Network/disk are due on this tick: always while the panel is open, else per the Scan Speed setting.
    func netDiskDue() -> Bool {
        if popover.isShown || lastSampleTime == 0 { return true }
        let every = closedEvery
        if every < 0 { return false }
        return ProcessInfo.processInfo.systemUptime - lastSampleTime >= max(every, statsInterval) - 0.6
    }

    /// Fresh network/disk reading before the panel or the menu shows it, when the last one is older than a tick.
    func sampleNetAndDiskIfStale() {
        if ProcessInfo.processInfo.systemUptime - lastSampleTime > statsInterval { sampleNetAndDisk() }
    }

    func refreshStats() {
        if let now = Sampler.cpuTicks() {
            if let last = lastTicks, let usage = CPUUsage.between(last, now) {
                cpu = usage
                cpuHistory.append(usage.total)
            }
            lastTicks = now
        }
        memory = Sampler.memory()
        if netDiskDue() { sampleNetAndDisk() }
        dashboard.cpu = cpu
        dashboard.cpuHistory = cpuHistory.values
        dashboard.memory = memory
        updateStatusImage()
        if popover.isShown { pushStatsToPage() }
    }

    func sampleNetAndDisk() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = lastSampleTime > 0 ? now - lastSampleTime : 0
        lastSampleTime = now
        func push(_ hist: inout [Double], _ v: Double) { hist.append(v); if hist.count > 60 { hist.removeFirst(hist.count - 60) } }

        if let t = CoreSampler.ticks() {
            if let last = lastCoreTicks, last.count == t.count { coreLoads = CoreSampler.loads(last, t) }
            lastCoreTicks = t
        }

        let n = SystemSampler.net()
        net = n
        if let iface = n.primary, let b = SystemSampler.netBytes(iface: iface) {
            if let last = lastNetBytes, last.iface == iface, dt > 0 {
                rxRate = Rate.perSecond(from: last.rx, to: b.rx, seconds: dt)
                txRate = Rate.perSecond(from: last.tx, to: b.tx, seconds: dt)
                push(&rxHist, rxRate); push(&txHist, txRate)
            }
            lastNetBytes = (iface, b.rx, b.tx)
        } else { rxRate = 0; txRate = 0; lastNetBytes = nil }

        disk = SystemSampler.disk()
        if let b = SystemSampler.diskBytes() {
            if let last = lastDiskBytes, dt > 0 {
                readRate = Rate.perSecond(from: last.read, to: b.read, seconds: dt)
                writeRate = Rate.perSecond(from: last.written, to: b.written, seconds: dt)
                push(&readHist, readRate); push(&writeHist, writeRate)
            }
            lastDiskBytes = b
        }
        // SMART spawns `diskutil`: every 30 min, off the main thread.
        if now - lastSmartCheck > 1800 {
            lastSmartCheck = now
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let status = SystemSampler.smartStatus()
                DispatchQueue.main.async { self?.smart = status }
            }
        }
    }

    /// Public IP: only on the user's click in the System tab. One HTTPS GET to api.ipify.org
    /// (the only outside request Dev Tools makes); the answer is checked to be a bare IP before use.
    func lookUpPublicIP() {
        var req = URLRequest(url: URL(string: "https://api.ipify.org")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpShouldHandleCookies = false
        URLSession(configuration: .ephemeral).dataTask(with: req) { [weak self] data, _, _ in
            let text = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let ok = !text.isEmpty && text.count <= 45 && text.allSatisfy { $0.isHexDigit || $0 == "." || $0 == ":" }
            DispatchQueue.main.async {
                self?.web.evaluateJavaScript("window.setPublicIP && setPublicIP(\(ok ? "'\(text)'" : "null"))")
            }
        }.resume()
    }

    static let osName: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }()

    static func bootUptime() -> Double? {
        var tv = timeval(), len = MemoryLayout<timeval>.size, mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &len, nil, 0) == 0, tv.tv_sec > 0 else { return nil }
        return Date().timeIntervalSince1970 - Double(tv.tv_sec)
    }

    /// Sends the latest reading to the page (window.setStats in index.html): System tab + sidebar summary.
    func pushStatsToPage() {
        guard loaded, let cpu, let memory else { return }
        var load = [Double](repeating: 0, count: 3)
        let hasLoad = getloadavg(&load, 3) == 3
        var payload: [String: Any] = [
            "host": (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "",
            "os": Self.osName,
            "cores": ProcessInfo.processInfo.activeProcessorCount,
            "chip": CoreSampler.chipName,
            "machine": ["name": Machine.productName, "model": Machine.model, "kind": Machine.kind],
            "coreLoads": coreLoads,
            "cpu": ["total": cpu.total, "user": cpu.user, "system": cpu.system, "history": cpuHistory.values],
            "ram": ["percent": memory.usedPercent, "used": memory.used, "total": memory.total,
                    "segments": memory.segments,
                    "parts": [memory.app, memory.wired, memory.compressed, memory.cached]],
        ]
        if hasLoad { payload["load"] = load }
        // macOS's own verdict, the same one behind Activity Monitor's Memory Pressure graph: 1 normal, 2 warning, 4 critical.
        var pressure: Int32 = 0, pLen = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &pLen, nil, 0) == 0, pressure > 0 {
            payload["pressure"] = Int(pressure)
        }
        var freeLevel: Int32 = 0, fLen = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &freeLevel, &fLen, nil, 0) == 0 { payload["memFree"] = Int(freeLevel) }
        var swap = xsw_usage(), swapLen = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapLen, nil, 0) == 0 {
            payload["swap"] = ["used": swap.xsu_used, "total": swap.xsu_total]
        }
        if let up = Self.bootUptime() { payload["uptime"] = up }
        if let n = net {
            var netDict: [String: Any] = [
                "kind": n.kind, "router": n.router ?? NSNull(), "dns": n.dns,
                "addrs": n.addresses.map { ["label": $0.label, "iface": $0.iface, "ip": $0.ip] },
                "rx": rxRate, "tx": txRate, "rxHist": rxHist, "txHist": txHist,
            ]
            if let w = n.wifi {
                let q = Signal.of(rssi: w.rssi)
                netDict["wifi"] = ["rssi": w.rssi, "noise": w.noise, "tx": w.txRate, "channel": w.channel,
                                   "band": w.band, "quality": q.rawValue, "bars": q.bars]
            }
            payload["net"] = netDict
        }
        if let b = BatterySampler.read() {
            var bd: [String: Any] = ["percent": b.percent, "charging": b.charging, "onAC": b.onAC, "full": b.full]
            if let v = b.minutesLeft { bd["minutes"] = v }
            if let v = b.health { bd["health"] = v }
            if let v = b.cycles { bd["cycles"] = v }
            if let v = b.temperature { bd["temp"] = v }
            payload["battery"] = bd
        }
        if let d = disk {
            payload["disk"] = [
                "name": d.name, "total": d.total, "free": d.free, "percent": d.usedPercent, "smart": smart ?? NSNull(),
                "read": readRate, "write": writeRate, "readHist": readHist, "writeHist": writeHist,
                "totalRead": lastDiskBytes?.read ?? 0, "totalWritten": lastDiskBytes?.written ?? 0,
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.setStats && setStats(\(json))")
    }

    func updateStatusImage() {
        let cpuText = cpu.map { Fmt.percent($0.total) } ?? "–"
        let ramText = memory.map { Fmt.percent($0.usedPercent) } ?? "–"
        let hot = (cpu?.total ?? 0) >= Level.hotPercent || (memory?.usedPercent ?? 0) >= Level.hotPercent
        item.length = StatusImage.width(showStats: showStats) + 6
        item.button?.image = StatusImage.make(showStats: showStats, cpu: cpuText, ram: ramText, hot: showStats && hot)
        item.button?.toolTip = "Dev Tools  (⌃⌥T) · CPU \(cpuText) · RAM \(ramText)"
    }

    @objc func toggleShowStats() { showStats.toggle(); updateStatusImage() }

    @objc func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    // Launching the app again (Dock, Spotlight) opens the panel.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { show(); return false }

    @objc func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() } else { toggle() }
    }

    func toggle() { popover.isShown ? popover.performClose(nil) : show() }

    func show() {
        guard let b = item.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        sampleNetAndDiskIfStale()
        pushStatsToPage()
        popover.contentViewController?.view.window?.makeKey()
        web.window?.makeFirstResponder(web)
    }

    func showMenu() {
        let m = NSMenu()
        sampleNetAndDiskIfStale()
        dashboardItem.menu?.removeItem(dashboardItem) // reuse the same view across menus
        m.addItem(dashboardItem)
        m.addItem(withTitle: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "")
        if let n = net {
            var line = "↓ \(Fmt.rate(rxRate))   ↑ \(Fmt.rate(txRate))"
            if let w = n.wifi { line += "   ·   Wi-Fi \(w.rssi) dBm (\(Signal.of(rssi: w.rssi).rawValue))" }
            m.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false
        }
        if let d = disk {
            let line = "\(d.name): \(Fmt.bytes(Double(d.free))) free of \(Fmt.bytes(Double(d.total)))" + (smart.map { "  ·  SMART \($0)" } ?? "")
            m.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false
        }
        m.addItem(withTitle: "Open System Tab", action: #selector(openSystemTab), keyEquivalent: "")
        let stats = m.addItem(withTitle: "Show CPU/RAM in Menu Bar", action: #selector(toggleShowStats), keyEquivalent: "")
        stats.state = showStats ? .on : .off
        m.addItem(scanSpeedItem())
        m.addItem(.separator())
        m.addItem(withTitle: "Open  (⌃⌥T)", action: #selector(openFromMenu), keyEquivalent: "")
        m.addItem(withTitle: "Reload", action: #selector(reload), keyEquivalent: "")
        m.addItem(.separator())
        let login = m.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Dev Tools", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in m.items where i.action != nil && i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        item.menu = m
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// "Scan Speed" submenu: refresh interval, and how often network/disk are read while the panel is closed.
    func scanSpeedItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Scan Speed", action: nil, keyEquivalent: ""), sub = NSMenu()
        sub.addItem(withTitle: "Refresh CPU & RAM", action: nil, keyEquivalent: "").isEnabled = false
        for v in Self.statsIntervals {
            let i = sub.addItem(withTitle: "Every \(Int(v)) s" + (v == 2 ? " (default)" : ""), action: #selector(setStatsInterval(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = v; i.state = v == statsInterval ? .on : .off; i.indentationLevel = 1
        }
        sub.addItem(.separator())
        sub.addItem(withTitle: "Network & Disk While Closed", action: nil, keyEquivalent: "").isEnabled = false
        for (v, title) in Self.closedChoices {
            let i = sub.addItem(withTitle: title + (v == 10 ? " (default)" : ""), action: #selector(setClosedEvery(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = v; i.state = v == closedEvery ? .on : .off; i.indentationLevel = 1
        }
        item.submenu = sub
        return item
    }

    @objc func setStatsInterval(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? TimeInterval else { return }
        statsInterval = v; restartStatsTimer()
    }

    @objc func setClosedEvery(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? TimeInterval else { return }
        closedEvery = v
    }

    @objc func openFromMenu() { show() }
    @objc func openSystemTab() { switchTab("sys"); show() }
    @objc func reload() { web.reloadFromOrigin() }
    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    // Accessory apps get no visible menu bar, but a main menu is still needed for ⌘C/⌘V/⌘A/⌘Z to reach the web view.
    func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(closePopover), keyEquivalent: "w").target = self
        edit.addItem(withTitle: "Reload", action: #selector(reload), keyEquivalent: "r").target = self
        NSApp.mainMenu = main
    }
    // `DevTools --selftest`: load the page, round-trip the clipboard bridge, print the result and quit.
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        loaded = true
        if let t = pendingTab { pendingTab = nil; switchTab(t) }
        pushStatsToPage()
        guard selfTest else { return }
        // Two samples (≥ 2 s) are needed before rates exist: push, then read back what the System tab shows.
        refreshStats()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [self] in
            refreshStats(); pushStatsToPage()
            w.evaluateJavaScript("[...document.querySelectorAll('#sys .big, #sys [data-rx], #sys [data-tx], #sys [data-rd], #sys [data-wr], #sysHost, #sys .kv .val, #sys .pill, #sys [data-m=swap] b, #xr text')].map(e => e.textContent).filter(Boolean).join(' | ')") { r, e in
                print("system:", r ?? e as Any)
            }
        }
        let js = "await new Promise(r => setTimeout(r, 2600)); await navigator.clipboard.writeText('devtools-selftest'); " +
                 "return [document.title, typeof tick, await navigator.clipboard.readText()].join(' | ')"
        let saved = NSPasteboard.general.string(forType: .string)
        w.callAsyncJavaScript(js, arguments: [:], in: nil, in: .page) { r in
            print("selftest:", (try? r.get()) as Any)
            NSPasteboard.general.clearContents()
            if let saved { NSPasteboard.general.setString(saved, forType: .string) }
            exit(0)
        }
    }
    // devtools://json and devtools://timestamp (used by the widget) open the panel on that tab.
    var loaded = false
    var pendingTab: String?
    @objc func handleURL(_ e: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = e.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let u = URL(string: s) else { return }
        let tab = ["json": "json", "encode": "enc", "generate": "gen", "system": "sys"][u.host ?? ""] ?? "ts"
        DispatchQueue.main.async { [self] in
            if loaded { switchTab(tab) } else { pendingTab = tab }
            show()
        }
    }
    func switchTab(_ t: String) { web.evaluateJavaScript("setTab('\(t)')") }

    @objc func closePopover() { popover.performClose(nil) }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, ctx in
            let me = Unmanaged<AppDelegate>.fromOpaque(ctx!).takeUnretainedValue()
            DispatchQueue.main.async { me.toggle() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let id = EventHotKeyID(signature: OSType(0x44455654), id: 1) // 'DEVT'
        RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey), id,
                            GetApplicationEventTarget(), 0, &hotKey)
    }
}


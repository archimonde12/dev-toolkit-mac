import AppKit

if CommandLine.arguments.contains("--selftest") {
    setvbuf(stdout, nil, _IONBF, 0)
    Task { @MainActor in exit(await SelfTest.run()) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { print("SELFTEST timeout"); exit(2) }
    dispatchMain()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
    withExtendedLifetime(delegate) {
        app.run()
    }
}

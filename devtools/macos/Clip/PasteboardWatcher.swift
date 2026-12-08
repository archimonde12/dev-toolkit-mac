import AppKit

/// Polls the pasteboard's changeCount (cheap, no content read) and reads the
/// plain-text content only when it changed and the filter allows it.
final class PasteboardWatcher {
    private let pasteboard: NSPasteboard
    private var lastChangeCount: Int
    private var timer: Timer?

    /// While paused, changes are skipped and never imported later.
    var isPaused = false
    var onText: ((String) -> Void)?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        // Whatever was on the clipboard before launch is not imported.
        self.lastChangeCount = pasteboard.changeCount
    }

    func start(interval: TimeInterval = 0.4) {
        stop()
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer.tolerance = interval / 4
        RunLoop.main.add(timer, forMode: .common) // keeps running while a menu is open
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Checks for a change once. Returns the recorded text (used by tests).
    @discardableResult
    func poll() -> String? {
        let current = pasteboard.changeCount
        guard current != lastChangeCount else { return nil }
        lastChangeCount = current
        guard !isPaused else { return nil }

        let types = pasteboard.types?.map(\.rawValue) ?? []
        guard ClipFilter.shouldRecord(types: types),
              let text = pasteboard.string(forType: .string) else { return nil }
        onText?(text)
        return text
    }

    /// Treats the current pasteboard state as already seen (nothing recorded).
    /// Used after the translate feature's temporary ⌘C + restore.
    func resync() {
        lastChangeCount = pasteboard.changeCount
    }

    /// Puts text on the pasteboard as plain text. Our own write is not recorded again.
    func write(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        lastChangeCount = pasteboard.changeCount
    }
}

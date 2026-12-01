import AppKit
import Carbon.HIToolbox

/// Floating result window near the mouse. Esc closes, ↩ or ⌘C copies the translation.
final class TranslatePanelWindow: NSPanel {
    var onEscape: (() -> Void)?
    var onCopy: (() -> Void)?
    var hasTextSelection: () -> Bool = { false }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let command = event.modifierFlags.contains(.command)
            switch Int(event.keyCode) {
            case kVK_Escape:
                onEscape?(); return
            case kVK_Return, kVK_ANSI_KeypadEnter:
                onCopy?(); return
            case kVK_ANSI_C where command && !hasTextSelection():
                onCopy?(); return
            default:
                break
            }
        }
        super.sendEvent(event)
    }
}

@MainActor
final class TranslatePanel: NSObject, NSWindowDelegate {
    private let panel: TranslatePanelWindow
    private let headerLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let sourceLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private var translation: String?

    /// Called with the translation when the user copies it.
    var onCopy: ((String) -> Void)?

    private static let width: CGFloat = 480

    override init() {
        panel = TranslatePanelWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: true)
        super.init()
        configure()
    }

    // MARK: Public

    func showLoading(source: String, engine: TranslateEngine) {
        translation = nil
        headerLabel.stringValue = "Anh → Việt  ·  \(engine.label)"
        setBody("Đang dịch…", dimmed: true)
        sourceLabel.stringValue = Self.excerpt(source)
        hintLabel.stringValue = "⎋ đóng"
        present(resetPosition: true)
    }

    func showResult(_ text: String) {
        translation = text
        setBody(text, dimmed: false)
        hintLabel.stringValue = "↩ hoặc ⌘C: chép bản dịch  ·  ⎋ đóng"
        present(resetPosition: false)
    }

    func showError(_ message: String, source: String? = nil, engine: TranslateEngine? = nil) {
        translation = nil
        if let engine { headerLabel.stringValue = "Anh → Việt  ·  \(engine.label)" }
        if let source { sourceLabel.stringValue = Self.excerpt(source) }
        if source == nil && !panel.isVisible { sourceLabel.stringValue = "" }
        setBody("⚠︎ " + message, dimmed: false)
        hintLabel.stringValue = "⎋ đóng"
        present(resetPosition: !panel.isVisible)
    }

    func close() {
        panel.orderOut(nil)
    }

    // MARK: Layout

    private func configure() {
        panel.level = .popUpMenu
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.close() }
        panel.onCopy = { [weak self] in self?.copyAndClose() }
        panel.hasTextSelection = { [weak self] in
            guard let self else { return false }
            return self.textView.selectedRange().length > 0
        }

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 14
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = .secondaryLabelColor

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true

        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        sourceLabel.font = .systemFont(ofSize: 11)
        sourceLabel.textColor = .tertiaryLabelColor
        sourceLabel.maximumNumberOfLines = 2
        sourceLabel.lineBreakMode = .byTruncatingTail
        sourceLabel.isSelectable = false

        hintLabel.font = .systemFont(ofSize: 10)
        hintLabel.textColor = .tertiaryLabelColor

        for view in [headerLabel, scrollView, sourceLabel, hintLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(view)
        }
        let inset: CGFloat = 16
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            headerLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            headerLabel.trailingAnchor.constraint(lessThanOrEqualTo: effect.trailingAnchor, constant: -inset),

            scrollView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            scrollView.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -inset),

            sourceLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 10),
            sourceLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            sourceLabel.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -inset),

            hintLabel.topAnchor.constraint(equalTo: sourceLabel.bottomAnchor, constant: 6),
            hintLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            hintLabel.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -10),
        ])
    }

    private func setBody(_ text: String, dimmed: Bool) {
        textView.string = text
        textView.textColor = dimmed ? .secondaryLabelColor : .labelColor
        textView.setSelectedRange(NSRange(location: 0, length: 0))
    }

    private func present(resetPosition: Bool) {
        // Height follows the text, capped so long passages scroll.
        let textWidth = Self.width - 32
        let bodyHeight = (textView.string as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: textView.font ?? NSFont.systemFont(ofSize: 14)]).height
        let clampedBody = min(max(ceil(bodyHeight) + 4, 22), 320)
        let sourceHeight: CGFloat = sourceLabel.stringValue.isEmpty ? 0 : 30
        let height = 12 + 16 + 8 + clampedBody + 10 + sourceHeight + 6 + 14 + 10

        var frame = panel.frame
        frame.size = NSSize(width: Self.width, height: height)
        if resetPosition || !panel.isVisible {
            frame.origin = Self.originNearMouse(size: frame.size)
        } else {
            frame.origin.y += panel.frame.height - height // grow downwards, keep the top edge
        }
        panel.setFrame(frame, display: true)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: max(bodyHeight, clampedBody))
        panel.makeKeyAndOrderFront(nil)
    }

    private static func originNearMouse(size: NSSize) -> NSPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin = NSPoint(x: mouse.x - 40, y: mouse.y - size.height - 16)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        if origin.y < visible.minY + 8 { origin.y = min(mouse.y + 16, visible.maxY - size.height - 8) }
        return origin
    }

    private static func excerpt(_ source: String) -> String {
        let oneLine = source.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "Gốc: " + (oneLine.count > 220 ? String(oneLine.prefix(220)) + "…" : oneLine)
    }

    private func copyAndClose() {
        if let translation { onCopy?(translation) }
        close()
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        close() // clicked elsewhere
    }
}

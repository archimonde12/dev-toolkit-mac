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

/// Result window of ⌃⇧T T. One scrolling text view, in sections: the source in full, the translation,
/// the dictionary entry (1–3 words, from Lạc Việt, offline) and Claude's notes on hard terms (Haiku only).
/// ↩ / ⌘C copy the translation only; a selection inside the panel copies as usual.
@MainActor
final class TranslatePanel: NSObject, NSWindowDelegate {
    private let panel: TranslatePanelWindow
    private let headerLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let textView = NSTextView()
    private let scrollView = NSScrollView()
    private let hintLabel = NSTextField(labelWithString: "")

    private var source = ""
    private var engine: TranslateEngine?
    private var entry: DictEntry?
    private var translation: String?
    private var terms: [HaikuAPI.Term] = []
    private var error: String?
    private var startedAt = Date()
    private var elapsed: TimeInterval?

    /// Called with the translation when the user copies it.
    var onCopy: ((String) -> Void)?

    private static let width: CGFloat = 500
    private static let maxBody: CGFloat = 460
    private static let maxSource = 8_000
    /// Second-level text (source, examples, notes): readable on the dark HUD, quieter than the translation.
    private static let soft = NSColor.labelColor.withAlphaComponent(0.72)

    override init() {
        panel = TranslatePanelWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: true)
        super.init()
        configure()
    }

    // MARK: Public

    func showLoading(source: String, engine: TranslateEngine, entry: DictEntry? = nil) {
        self.source = source; self.engine = engine; self.entry = entry
        translation = nil; terms = []; error = nil; elapsed = nil; startedAt = Date()
        render(resetPosition: true)
    }

    func showResult(_ text: String, terms: [HaikuAPI.Term] = []) {
        translation = text; self.terms = terms; error = nil
        elapsed = Date().timeIntervalSince(startedAt)
        render(resetPosition: false)
    }

    func showError(_ message: String, source: String? = nil, engine: TranslateEngine? = nil) {
        if let engine { self.engine = engine }
        if let source { self.source = source } else if !panel.isVisible { self.source = ""; entry = nil }
        translation = nil; terms = []; error = message; elapsed = nil
        render(resetPosition: !panel.isVisible)
    }

    func close() {
        panel.orderOut(nil)
    }

    // MARK: Content

    private func render(resetPosition: Bool) {
        headerLabel.stringValue = "Anh → Việt" + (engine.map { "  ·  \($0.label)" } ?? "")
        let words = source.split(whereSeparator: \.isWhitespace).count
        var meta: [String] = []
        if words > 0 { meta.append("\(words) từ") }
        if let elapsed, elapsed >= 0.05 { meta.append(String(format: "%.1f giây", elapsed).replacingOccurrences(of: ".", with: ",")) }
        metaLabel.stringValue = meta.joined(separator: " · ")
        hintLabel.stringValue = translation != nil ? "↩ hoặc ⌘C: chép bản dịch  ·  Esc: đóng" : "Esc: đóng"

        let out = NSMutableAttributedString()
        if !source.isEmpty {
            section(out, "Gốc")
            let shown = source.count > Self.maxSource ? String(source.prefix(Self.maxSource)) + "…" : source
            out.append(Self.text(shown.trimmingCharacters(in: .whitespacesAndNewlines), size: 13, color: Self.soft))
        }
        section(out, "Bản dịch")
        if let error {
            out.append(Self.text("⚠︎ " + error, size: 14, color: .systemOrange))
        } else if let translation {
            out.append(Self.text(translation, size: 15, color: .labelColor, weight: .medium))
        } else {
            out.append(Self.text("Đang dịch…", size: 14, color: .tertiaryLabelColor))
        }
        if let entry { dictionary(out, entry) }
        if !terms.isEmpty {
            section(out, "Giải thích từ khó")
            for (i, t) in terms.enumerated() {
                if i > 0 { out.append(Self.text("\n", size: 6, color: .clear)) }
                out.append(Self.text(t.term, size: 13, color: .labelColor, weight: .semibold))
                out.append(Self.text("  " + t.meaning, size: 13, color: Self.soft))
            }
        }
        textView.textStorage?.setAttributedString(out)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        present(resetPosition: resetPosition)
    }

    private func dictionary(_ out: NSMutableAttributedString, _ e: DictEntry) {
        section(out, "Từ điển Lạc Việt")
        out.append(Self.text(e.head, size: 14, color: .labelColor, weight: .semibold))
        if let ipa = e.ipa { out.append(Self.text("   /\(ipa)/", size: 13, color: .secondaryLabelColor)) }
        for g in e.groups {
            out.append(Self.text("\n" + g.pos, size: 11.5, color: .systemTeal, weight: .semibold))
            for (i, sense) in g.senses.enumerated() {
                out.append(Self.text("\n\(i + 1). ", size: 13, color: .tertiaryLabelColor))
                out.append(Self.text(sense.text, size: 13, color: .labelColor, indent: 16))
                if let ex = sense.example {
                    out.append(Self.text("\n" + ex, size: 12, color: Self.soft, italic: true, indent: 16, first: 16))
                }
            }
        }
        if let syn = e.synonyms {
            out.append(Self.text("\nĐồng nghĩa: ", size: 12, color: .tertiaryLabelColor))
            out.append(Self.text(syn, size: 12, color: Self.soft))
        }
    }

    private func section(_ out: NSMutableAttributedString, _ title: String) {
        let first = out.length == 0
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = first ? 0 : 12
        p.paragraphSpacing = 3
        out.append(NSAttributedString(string: (first ? "" : "\n") + title + "\n", attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p, .kern: 0.3,
        ]))
    }

    private static func text(_ s: String, size: CGFloat, color: NSColor,
                             weight: NSFont.Weight = .regular, italic: Bool = false,
                             indent: CGFloat = 0, first: CGFloat = 0) -> NSAttributedString {
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.headIndent = indent          // wrapped lines of a sense or an example line up under its text
        p.firstLineHeadIndent = first
        return NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p])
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
        headerLabel.lineBreakMode = .byTruncatingTail
        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        metaLabel.textColor = .tertiaryLabelColor
        metaLabel.alignment = .right

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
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

        hintLabel.font = .systemFont(ofSize: 10)
        hintLabel.textColor = .tertiaryLabelColor

        for view in [headerLabel, metaLabel, scrollView, hintLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(view)
        }
        let inset: CGFloat = 16
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            headerLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            metaLabel.firstBaselineAnchor.constraint(equalTo: headerLabel.firstBaselineAnchor),
            metaLabel.leadingAnchor.constraint(greaterThanOrEqualTo: headerLabel.trailingAnchor, constant: 10),
            metaLabel.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -inset),

            scrollView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 10),
            scrollView.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            scrollView.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -inset),

            hintLabel.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 10),
            hintLabel.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: inset),
            hintLabel.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -10),
        ])
        metaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func present(resetPosition: Bool) {
        // Height follows the content, capped so long passages scroll.
        let textWidth = Self.width - 32
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: 10)
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            tc.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
            lm.ensureLayout(for: tc)
        }
        let bodyHeight = ceil(textView.layoutManager?.usedRect(for: textView.textContainer!).height ?? 22) + 4
        let clampedBody = min(max(bodyHeight, 22), Self.maxBody)
        let height = 12 + 16 + 10 + clampedBody + 10 + 14 + 10

        var frame = panel.frame
        frame.size = NSSize(width: Self.width, height: height)
        if resetPosition || !panel.isVisible {
            frame.origin = Self.originNearMouse(size: frame.size)
        } else {
            frame.origin.y += panel.frame.height - height // grow downwards, keep the top edge
        }
        panel.setFrame(frame, display: true)
        textView.frame = NSRect(x: 0, y: 0, width: textWidth, height: max(bodyHeight, clampedBody))
        textView.scroll(.zero)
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

    private func copyAndClose() {
        if let translation { onCopy?(translation) }
        close()
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        close() // clicked elsewhere
    }

    #if DEBUG_PANEL
    /// Renders the panel with canned data into a PNG, to look at the layout without the hotkey.
    func snapshot(to url: URL) {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    #endif
}

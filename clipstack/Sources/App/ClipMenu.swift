import AppKit

/// Everything the status menu shows, captured when it opens.
struct ClipMenuState {
    var clips: [String]
    var capacity: Int
    var isPaused: Bool
    var autoPaste: Bool
    var needsAccessibility: Bool
    var clearOnLock: Bool
    var launchAtLogin: Bool
    var hotKeyMissing: Bool
    var translateHotKeyMissing: Bool
    var clipboardDenied: Bool
    var engineIsHaiku: Bool
    var haikuKeyReady: Bool
    var shortcutLabel: String
    var translateLabel: String
}

/// Menu item actions (all sent to `target`). Clip items carry their text in `representedObject`.
struct ClipMenuActions {
    let target: AnyObject
    let pick: Selector
    let togglePause: Selector
    let toggleAutoPaste: Selector
    let grantAccessibility: Selector
    let toggleClearOnLock: Selector
    let toggleLaunchAtLogin: Selector
    let useApple: Selector
    let useHaiku: Selector
    let enterAPIKey: Selector
    let deleteAPIKey: Selector
    let clearAll: Selector
    let quit: Selector
}

/// Builds the status menu: header card, recent clips (1–9) with icons, older clips in a
/// submenu, then translation and settings grouped into their own levels.
@MainActor
enum ClipMenu {
    static let recentCount = 9

    static func populate(_ menu: NSMenu, state: ClipMenuState, actions: ClipMenuActions) {
        menu.removeAllItems()

        let header = NSMenuItem()
        header.view = ClipHeaderView(count: state.clips.count, capacity: state.capacity,
                                     paused: state.isPaused, shortcut: state.shortcutLabel)
        header.isEnabled = false
        menu.addItem(header)

        // Problems first, where they can't be missed.
        if state.hotKeyMissing {
            menu.addItem(warning("\(state.shortcutLabel) đang bị app khác chiếm",
                                 subtitle: "Chỉ chọn được từ menu này"))
        }
        if state.clipboardDenied {
            menu.addItem(warning("macOS đang chặn đọc clipboard",
                                 subtitle: "Cài đặt › Quyền riêng tư & Bảo mật"))
        }
        if state.autoPaste && state.needsAccessibility {
            let item = warning("Cần quyền Trợ năng để tự dán", subtitle: "Bấm để cấp quyền…")
            item.action = actions.grantAccessibility
            item.target = actions.target
            menu.addItem(item)
        }

        // History.
        if state.clips.isEmpty {
            let empty = NSMenuItem(title: "Chưa có mục nào", action: nil, keyEquivalent: "")
            empty.subtitle = "Copy gì đó rồi mở lại menu"
            empty.image = plain("tray")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            menu.addItem(.sectionHeader(title: "Gần đây"))
            for (i, text) in state.clips.prefix(recentCount).enumerated() {
                menu.addItem(clipItem(text, number: i + 1, actions: actions))
            }
            let older = state.clips.dropFirst(recentCount)
            if !older.isEmpty {
                let item = NSMenuItem(title: "Cũ hơn", action: nil, keyEquivalent: "")
                item.image = plain("clock.arrow.circlepath")
                item.badge = NSMenuItemBadge(count: older.count)
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                older.forEach { submenu.addItem(clipItem($0, number: nil, actions: actions)) }
                item.submenu = submenu
                menu.addItem(item)
            }
        }

        // Translation.
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Dịch Anh → Việt"))
        menu.addItem(translateItem(state, actions))

        // Settings.
        menu.addItem(.separator())
        let pause = action(state.isPaused ? "Tiếp tục ghi" : "Tạm dừng ghi",
                           symbol: state.isPaused ? "play.fill" : "pause.circle",
                           chip: state.isPaused ? .systemOrange : nil,
                           actions.togglePause, actions)
        menu.addItem(pause)
        menu.addItem(settingsItem(state, actions))

        menu.addItem(.separator())
        let clear = action("Xoá toàn bộ lịch sử", symbol: "trash.fill", chip: .systemRed, actions.clearAll, actions)
        clear.isEnabled = !state.clips.isEmpty
        menu.addItem(clear)
        let quit = action("Thoát ClipStack", symbol: "xmark.circle", chip: nil, actions.quit, actions)
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    // MARK: Clip rows

    private static func clipItem(_ text: String, number: Int?, actions: ClipMenuActions) -> NSMenuItem {
        let item = NSMenuItem(title: ClipFormat.menuTitle(text), action: actions.pick,
                              keyEquivalent: number.map(String.init) ?? "")
        item.keyEquivalentModifierMask = []
        let kind = ClipKind.of(text)
        item.subtitle = ClipFormat.menuSubtitle(text, kind: kind)
        item.image = clipIcon(text, kind: kind)
        item.representedObject = text
        item.target = actions.target
        return item
    }

    /// Coloured chip with a white glyph: stays readable on the blue selection highlight
    /// (plain coloured glyphs vanish there, and they don't flip to white like template images).
    static func clipIcon(_ text: String, kind: ClipKind) -> NSImage? {
        if kind == .color, let rgb = ClipKind.rgb(text) {
            return swatch(NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1))
        }
        switch kind {
        case .link: return chip("link", .systemBlue)
        case .email: return chip("envelope.fill", .systemTeal)
        case .number: return chip("number", .systemOrange)
        case .code: return chip("chevron.left.forwardslash.chevron.right", .systemPurple)
        case .paragraph: return chip("text.alignleft", .systemIndigo)
        case .color, .text: return chip("text.quote", .systemGray)
        }
    }

    private static func swatch(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            color.setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.7).setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        return image
    }

    // MARK: Translation

    private static func translateItem(_ state: ClipMenuState, _ actions: ClipMenuActions) -> NSMenuItem {
        let engine = state.engineIsHaiku ? "Claude Haiku" : "Apple (offline)"
        let item = NSMenuItem(title: "Dịch bằng \(engine)", action: nil, keyEquivalent: "")
        item.subtitle = state.translateHotKeyMissing
            ? "⚠︎ ⌃⇧T đang bị app khác chiếm"
            : "Bôi đen rồi bấm \(state.translateLabel)"
        item.image = chip("translate", state.engineIsHaiku ? .systemOrange : .systemGreen)

        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let apple = action("Apple", symbol: "lock.shield.fill", chip: .systemGreen, actions.useApple, actions)
        apple.subtitle = "Offline, text không rời máy"
        apple.state = state.engineIsHaiku ? .off : .on
        submenu.addItem(apple)
        let haiku = action("Claude Haiku", symbol: "sparkles", chip: .systemOrange, actions.useHaiku, actions)
        haiku.subtitle = "Gửi text lên Anthropic" + (state.haikuKeyReady ? "" : " · chưa có key")
        haiku.state = state.engineIsHaiku ? .on : .off
        submenu.addItem(haiku)
        submenu.addItem(.separator())
        submenu.addItem(action(state.haikuKeyReady ? "Đổi API key Claude…" : "Nhập API key Claude…",
                               symbol: "key", chip: nil, actions.enterAPIKey, actions))
        if state.haikuKeyReady {
            submenu.addItem(action("Xoá API key Claude", symbol: "key.slash", chip: nil,
                                   actions.deleteAPIKey, actions))
        }
        item.submenu = submenu
        return item
    }

    // MARK: Settings

    private static func settingsItem(_ state: ClipMenuState, _ actions: ClipMenuActions) -> NSMenuItem {
        let item = NSMenuItem(title: "Cài đặt", action: nil, keyEquivalent: "")
        item.image = plain("gearshape")
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let autoPaste = action("Tự dán sau khi chọn", symbol: "doc.on.clipboard", chip: nil,
                               actions.toggleAutoPaste, actions)
        autoPaste.subtitle = state.autoPaste && state.needsAccessibility ? "Cần quyền Trợ năng" : "Chọn xong là dán luôn"
        autoPaste.state = state.autoPaste ? .on : .off
        submenu.addItem(autoPaste)

        let clearOnLock = action("Xoá lịch sử khi khoá máy / ngủ", symbol: "lock", chip: nil,
                                 actions.toggleClearOnLock, actions)
        clearOnLock.state = state.clearOnLock ? .on : .off
        submenu.addItem(clearOnLock)

        let login = action("Mở cùng macOS", symbol: "power.circle", chip: nil,
                           actions.toggleLaunchAtLogin, actions)
        login.state = state.launchAtLogin ? .on : .off
        submenu.addItem(login)

        item.submenu = submenu
        return item
    }

    // MARK: Helpers

    private static func warning(_ title: String, subtitle: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.subtitle = subtitle
        item.image = chip("exclamationmark", .systemYellow)
        return item
    }

    /// `chip: nil` → monochrome template icon (macOS flips it to white on highlight).
    private static func action(_ title: String, symbol name: String, chip color: NSColor?,
                               _ selector: Selector, _ actions: ClipMenuActions) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = actions.target
        item.image = color.map { chip(name, $0) } ?? plain(name)
        return item
    }

    static func plain(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
    }

    /// 18 pt rounded square in `color` with a white glyph, like the icons in System Settings.
    static func chip(_ name: String, _ color: NSColor) -> NSImage {
        let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
                .applying(.init(paletteColors: [.white])))
        return NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            color.setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.35).setStroke()
            path.lineWidth = 0.5
            path.stroke()
            if let glyph {
                let size = glyph.size
                glyph.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                      width: size.width, height: size.height))
            }
            return true
        }
    }

    static func symbol(_ name: String, _ color: NSColor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
    }
}

/// Non-clickable card at the top of the menu: name, fill level, privacy note, shortcut.
final class ClipHeaderView: NSView {
    private let count: Int
    private let capacity: Int
    private let paused: Bool
    private let shortcut: String

    init(count: Int, capacity: Int, paused: Bool, shortcut: String) {
        self.count = count
        self.capacity = capacity
        self.paused = paused
        self.shortcut = shortcut
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 84))
        autoresizingMask = [.width] // stretch to the menu's width
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: 10, dy: 4)
        let cardPath = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
        let accent: NSColor = paused ? .systemOrange : .controlAccentColor
        NSGradient(starting: accent.withAlphaComponent(0.16), ending: accent.withAlphaComponent(0.04))?
            .draw(in: cardPath, angle: 0)
        accent.withAlphaComponent(0.25).setStroke()
        cardPath.lineWidth = 0.5
        cardPath.stroke()

        let inner = card.insetBy(dx: 12, dy: 10)

        // Row 1: icon + name, count pill on the right.
        if let icon = ClipMenu.symbol("list.clipboard.fill", accent) {
            icon.draw(in: NSRect(x: inner.minX, y: inner.minY, width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        draw("ClipStack", at: NSPoint(x: inner.minX + 22, y: inner.minY - 1),
             font: .systemFont(ofSize: 13, weight: .bold), color: .labelColor)

        let pillText = "\(count) / \(capacity)"
        let pillFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let pillWidth = (pillText as NSString).size(withAttributes: [.font: pillFont]).width + 14
        let pill = NSRect(x: inner.maxX - pillWidth, y: inner.minY - 1, width: pillWidth, height: 18)
        accent.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 9, yRadius: 9).fill()
        draw(pillText, at: NSPoint(x: pill.minX + 7, y: pill.minY + 2), font: pillFont, color: accent)

        // Row 2: fill bar.
        let bar = NSRect(x: inner.minX, y: inner.minY + 24, width: inner.width, height: 5)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 2.5, yRadius: 2.5).fill()
        let fill = capacity > 0 ? CGFloat(min(count, capacity)) / CGFloat(capacity) : 0
        if fill > 0 {
            accent.setFill()
            NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: max(bar.width * fill, 5), height: bar.height),
                         xRadius: 2.5, yRadius: 2.5).fill()
        }

        // Row 3: status on the left, shortcut key cap on the right.
        let status = paused ? "Đang tạm dừng ghi" : "Chỉ lưu trong RAM"
        let statusSymbol = paused ? "pause.fill" : "lock.fill"
        let smallConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(.init(paletteColors: [paused ? NSColor.systemOrange : .secondaryLabelColor]))
        if let icon = NSImage(systemSymbolName: statusSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(smallConfig) {
            icon.draw(in: NSRect(x: inner.minX + 1, y: inner.minY + 38, width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        draw(status, at: NSPoint(x: inner.minX + 16, y: inner.minY + 36),
             font: .systemFont(ofSize: 11, weight: .medium),
             color: paused ? .systemOrange : .secondaryLabelColor)

        let keyFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let keyWidth = (shortcut as NSString).size(withAttributes: [.font: keyFont]).width + 12
        let key = NSRect(x: inner.maxX - keyWidth, y: inner.minY + 34, width: keyWidth, height: 18)
        let keyPath = NSBezierPath(roundedRect: key, xRadius: 5, yRadius: 5)
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        keyPath.fill()
        NSColor.labelColor.withAlphaComponent(0.2).setStroke()
        keyPath.lineWidth = 0.5
        keyPath.stroke()
        draw(shortcut, at: NSPoint(x: key.minX + 6, y: key.minY + 2), font: keyFont, color: .secondaryLabelColor)
        draw("mở bezel", rightAt: key.minX - 6, y: inner.minY + 36,
             font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
    }

    private func draw(_ text: String, at point: NSPoint, font: NSFont, color: NSColor) {
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
    }

    private func draw(_ text: String, rightAt x: CGFloat, y: CGFloat, font: NSFont, color: NSColor) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let width = (text as NSString).size(withAttributes: attrs).width
        (text as NSString).draw(at: NSPoint(x: x - width, y: y), withAttributes: attrs)
    }
}

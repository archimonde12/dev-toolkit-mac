import AppKit

/// Compact two-row menu bar image:
///   CPU  11%
///   RAM  82%
/// Normal: template image → macOS tints it exactly like system menu bar icons
/// (white/black, follows the transparent menu bar and wallpaper on macOS 26).
/// Hot (≥ threshold): the whole image is drawn red so it stands out.
enum StatusImage {
    static let size = NSSize(width: 43, height: 18) // fits "CPU 100%" with a gap

    static func make(cpu: String, cpuHot: Bool, ram: String, ramHot: Bool) -> NSImage {
        let hot = cpuHot || ramHot
        let image = NSImage(size: size, flipped: false) { rect in
            let color: NSColor = hot ? .systemRed : .black // black = full opacity for template tinting
            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7.5, weight: .bold),
                .foregroundColor: color,
            ]
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold),
                .foregroundColor: color,
            ]

            func row(_ label: String, _ value: String, baseline y: CGFloat) {
                (label as NSString).draw(at: NSPoint(x: 0, y: y + 1), withAttributes: labelAttrs)
                let text = value as NSString
                let width = text.size(withAttributes: valueAttrs).width
                text.draw(at: NSPoint(x: rect.width - width, y: y), withAttributes: valueAttrs)
            }

            row("CPU", cpu, baseline: 7.5)
            row("RAM", ram, baseline: -1.5)
            return true
        }
        image.isTemplate = !hot
        return image
    }
}

import AppKit

/// Menu bar image for Dev Tools: the `{}` glyph, optionally followed by two compact rows
///   {}  CPU  11%
///       RAM  82%
/// Normal: template image → macOS tints it like system menu bar icons.
/// Hot (≥ threshold): the whole image (glyph included) is drawn red so it stands out.
enum StatusImage {
    static let height: CGFloat = 18
    static let glyphWidth: CGFloat = 18
    static let statsWidth: CGFloat = 43   // fits "CPU 100%" with a gap
    static let gap: CGFloat = 4

    static func width(showStats: Bool) -> CGFloat {
        showStats ? glyphWidth + gap + statsWidth : glyphWidth
    }

    /// `cpu`/`ram` are preformatted ("11%", "–"); ignored when `showStats` is false.
    static func make(showStats: Bool, cpu: String = "", ram: String = "", hot: Bool = false) -> NSImage {
        let size = NSSize(width: width(showStats: showStats), height: height)
        let color: NSColor = hot ? .systemRed : .black // black = full opacity for template tinting
        let image = NSImage(size: size, flipped: false) { rect in
            // Glyph, vertically centred in its slot.
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
                .applying(.init(paletteColors: [color]))
            if let glyph = NSImage(systemSymbolName: "curlybraces", accessibilityDescription: "Dev Tools")?
                .withSymbolConfiguration(config) {
                let g = glyph.size
                glyph.draw(in: NSRect(x: (glyphWidth - g.width) / 2, y: (rect.height - g.height) / 2,
                                      width: g.width, height: g.height))
            }
            guard showStats else { return true }

            let labelAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7.5, weight: .bold), .foregroundColor: color,
            ]
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold), .foregroundColor: color,
            ]
            let x0 = glyphWidth + gap
            func row(_ label: String, _ value: String, baseline y: CGFloat) {
                (label as NSString).draw(at: NSPoint(x: x0, y: y + 1), withAttributes: labelAttrs)
                let text = value as NSString
                let w = text.size(withAttributes: valueAttrs).width
                text.draw(at: NSPoint(x: rect.width - w, y: y), withAttributes: valueAttrs)
            }
            row("CPU", cpu, baseline: 7.5)
            row("RAM", ram, baseline: -1.5)
            return true
        }
        image.isTemplate = !hot
        return image
    }
}

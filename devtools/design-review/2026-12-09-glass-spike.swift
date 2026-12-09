import AppKit
import WebKit

// Spike: does native Liquid Glass show through a transparent WKWebView in an NSPopover on macOS 27?
// Variant A: popover's own material, transparent web view. Variant B: NSGlassEffectView behind the web view.
let variant = CommandLine.arguments.dropFirst().first ?? "A"
let out = CommandLine.arguments.dropFirst(2).first ?? "/tmp/out.png"

final class Stripes: NSView {
    override func draw(_ r: NSRect) {
        let cs: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple]
        for i in 0..<24 { cs[i % cs.count].setFill(); NSRect(x: CGFloat(i) * 40, y: 0, width: 40, height: bounds.height).fill() }
        let s = "Background text to check blur and refraction" as NSString
        for y in stride(from: 20, to: Int(bounds.height), by: 40) {
            s.draw(at: NSPoint(x: 30, y: y), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 22), .foregroundColor: NSColor.black])
        }
    }
}

let html = """
<!doctype html><html><head><style>
html,body{margin:0;background:transparent;font:13px -apple-system;color:#111}
@media (prefers-color-scheme:dark){body{color:#eee}}
.rail{position:absolute;left:0;top:0;bottom:0;width:56px;background:rgb(0 0 0 / .08)}
.card{position:absolute;left:80px;top:20px;width:240px;padding:12px;border-radius:14px;background:Canvas}
.pill{position:absolute;left:80px;top:120px;padding:6px 14px;border-radius:99px;
  background:rgb(255 255 255 / .2);-webkit-backdrop-filter:blur(8px) saturate(1.6);backdrop-filter:blur(8px) saturate(1.6);
  box-shadow:inset 0 1px 0 rgb(255 255 255 / .6),inset 0 0 0 1px rgb(0 0 0 / .12)}
</style></head><body><div class=rail></div><div class=card>Solid card (content layer)</div><div class=pill>CSS glass pill</div>
<pre id=mq style="position:absolute;left:80px;top:170px"></pre>
<script>
const q=["(prefers-reduced-motion: reduce)","(prefers-reduced-transparency: reduce)","(prefers-contrast: more)","(prefers-color-scheme: dark)"];
document.getElementById('mq').textContent=q.map(x=>x+' '+matchMedia(x).matches+' supported='+(matchMedia(x).media!=='not all')).join('\\n')
 +'\\nlinear() '+CSS.supports('transition-timing-function','linear(0, 1)')
 +'\\nbackdrop-filter '+CSS.supports('backdrop-filter','blur(2px)')
 +'\\nbackdrop url() '+CSS.supports('backdrop-filter','url(#x)')
 +'\\ncorner-shape '+CSS.supports('corner-shape','squircle');
</script></body></html>
"""

final class App: NSObject, NSApplicationDelegate {
    var win: NSWindow!; let pop = NSPopover(); var web: WKWebView!
    func applicationDidFinishLaunching(_ n: Notification) {
        win = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        let bg = Stripes(frame: win.contentView!.bounds); win.contentView = bg
        let btn = NSButton(title: "anchor", target: nil, action: nil); btn.frame = NSRect(x: 420, y: 470, width: 80, height: 30); bg.addSubview(btn)
        win.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)

        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 460, height: 300))
        web.setValue(false, forKey: "drawsBackground")
        web.loadHTMLString(html, baseURL: nil)
        let box: NSView
        if variant == "B" {
            let g = NSGlassEffectView(frame: web.frame); g.contentView = web; g.cornerRadius = 0; box = g
        } else { box = NSView(frame: web.frame); box.addSubview(web) }
        let vc = NSViewController(); vc.view = box
        pop.contentViewController = vc; pop.contentSize = web.frame.size; pop.behavior = .applicationDefined; pop.animates = false
        pop.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
        if CommandLine.arguments.count > 3 { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            let id = self.pop.contentViewController!.view.window!.windowNumber
            web_eval(self.web) { txt in
                print("variant \(variant) mq:\n\(txt)")
                let p = Process(); p.launchPath = "/usr/sbin/screencapture"
                // capture region covering host window + popover
                let f = self.win.frame; let scr = NSScreen.main!.frame
                p.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(scr.height - f.maxY - 10)),\(Int(f.width)),\(Int(f.height + 10))", out]
                p.launch(); p.waitUntilExit(); print("captured \(out) status \(p.terminationStatus) popoverWin \(id)")
                NSApp.terminate(nil)
            }
        }
    }
}
func web_eval(_ w: WKWebView, _ done: @escaping (String) -> Void) {
    w.evaluateJavaScript("document.getElementById('mq').textContent") { r, e in done((r as? String) ?? "\(String(describing: e))") }
}
let app = NSApplication.shared; let d = App(); app.delegate = d; app.setActivationPolicy(.regular); app.run()

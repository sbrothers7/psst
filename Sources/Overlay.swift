import AppKit

/// A view that lets clicks through to what's under it (the menu bar icon's dot).
final class Dot: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }

/// The menu bar icon's dot, most urgent first: red not connected, yellow only peer-to-peer Wi-Fi reaches other Macs,
/// blue an update is out. nil: no dot.
func trayDotColor(connected: Bool, wifiOnly: Bool, update: Bool) -> NSColor? {
    !connected ? .systemRed : wifiOnly ? .systemYellow : update ? .systemBlue : nil
}

// MARK: - Overlay

class Panel: NSPanel {
    var canKey = true
    override var canBecomeKey: Bool { canKey }

    convenience init(_ rect: NSRect) {
        self.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        appearance = overlayAppearance
        animationBehavior = .none  // a panel fades out by default, and showing it again waits for that: Alt+Space twice lagged
    }

    /// In front, on the Space I'm on. A window on every Space that was hidden can come back on just one (seen with
    /// yabai, likely after the Dock restarted): the chat bar opened, took the keyboard, and showed on another Space.
    /// Showing it again doesn't move it. Moving it here, then every Space again on the next turn, does: both changes
    /// in one turn reach the window server as none.
    func showHere() {
        orderFrontRegardless()
        guard !isOnActiveSpace else { return }
        let all = collectionBehavior
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in self?.collectionBehavior = all }
    }

    /// The chat bar doesn't make Psst the active app, so the main menu's shortcuts may not reach it: wired by hand.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let keys: [String: Selector] = [
            "q": #selector(NSApplication.terminate(_:)), "x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
            "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)), "z": Selector(("undo:")),
        ]
        if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let sel = keys[e.charactersIgnoringModifiers ?? ""], NSApp.sendAction(sel, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: e)
    }
}

/// Text in a bubble or poll window. A plain label there is vibrant: macOS blends it with what's under it, which washed
/// emoji out, and tinted them blue on my messages.
final class Plain: NSTextField { override var allowsVibrancy: Bool { false } }

/// The feed's scroller stays hidden until you scroll up yourself, so opening the chat bar or a new message doesn't flash it.
final class FeedScroll: NSScrollView {
    override func scrollWheel(with e: NSEvent) {
        if !hasVerticalScroller, e.scrollingDeltaY > 0 { hasVerticalScroller = true }
        super.scrollWheel(with: e)
        if e.scrollingDeltaY > 0, contentView.bounds.minY <= 0 { (NSApp.delegate as? App)?.olderDMs() }  // at the top of a DM
    }
}

/// Blurred bubble. Dragging it moves the overlay unless locked; right-click shows its menu.
final class Flipped: NSView { override var isFlipped: Bool { true } }  // top-down scroll content
final class Row: NSView {  // a feed row, kept in time order
    var ts = 0.0, shownAt = 0.0, keep = false  // when it arrived (see fade); keep: never fades
    var right = false  // on the right edge (Settings > Appearance): it slides in from there
    var room: String?  // the room or DM ("@ana") it's in; nil: in all of them (typing)
    var msg: Msg?, text = ""  // the message shown and its text as sent: to reply to, react to, vote in
    weak var col: NSStackView?  // its header, bubble, then its reactions
    weak var head: NSView?  // name and picture, hidden under the same sender's message just before (see groupRows)
    weak var reacts: NSTextField?, seen: NSView?  // seen: ✓ beside my latest DM they've seen
    var key: String { "\(ts) \(msg?.from ?? "")" }  // what a reaction or vote names (Msg.re)
}
/// A menu bar app shows no menus, but its main menu still gives its windows (Settings, Help, updates) their shortcuts:
/// ⌘W, ⌘Q and editing.
func shortcutMenu() -> NSMenu {
    let main = NSMenu(), app = NSMenu(), edit = NSMenu(title: "Edit"), window = NSMenu(title: "Window")
    app.addItem(withTitle: "Quit Psst", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    for (title, action, key) in [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"),
                                 ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"),
                                 ("Select All", #selector(NSText.selectAll(_:)), "a")] {
        edit.addItem(withTitle: title, action: action, keyEquivalent: key)
    }
    window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    for m in [app, edit, window] {
        let i = NSMenuItem()
        i.submenu = m
        main.addItem(i)
    }
    return main
}

/// Resizes what's already drawn after Size changes: every font, wrap width and fixed size (a picture) in `v`, by `ratio`.
func rescale(_ v: NSView, by ratio: CGFloat) {
    if let t = v as? NSTextField {
        let a = NSMutableAttributedString(attributedString: t.attributedStringValue)
        a.enumerateAttribute(.font, in: NSRange(location: 0, length: a.length)) { f, r, _ in
            if let f = f as? NSFont { a.addAttribute(.font, value: f.withSize(f.pointSize * ratio), range: r) }
        }
        t.font = t.font.map { $0.withSize($0.pointSize * ratio) }
        t.attributedStringValue = a
        t.preferredMaxLayoutWidth *= ratio
    }
    (v as? NSImageView)?.imageScaling = .scaleProportionallyUpOrDown
    for c in v.constraints where type(of: c) == NSLayoutConstraint.self && c.firstItem === v && c.secondItem == nil
        && (c.firstAttribute == .width || c.firstAttribute == .height) { c.constant *= ratio }
    v.subviews.forEach { rescale($0, by: ratio) }
}

/// Settings > Appearance > Size: how big messages, the chat bar and the guide are. 1 = normal. Text and widths scale with it.
var uiScale: CGFloat {
    let s = UserDefaults.standard.double(forKey: "scale")
    return s == 0 ? 1 : min(max(CGFloat(s), 0.7), 1.6)
}
var barWidth: CGFloat { 380 * uiScale }  // the chat bar, and the feed column above it

/// A message's buttons (see messageButtons): the overlay never becomes key, so the first click counts.
final class IconButton: NSButton {
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    var lit = false {  // under the mouse
        didSet { if image != nil { contentTintColor = lit ? .labelColor : .secondaryLabelColor } else { alphaValue = lit ? 1 : 0.6 } }
    }
}

final class Bubble: NSVisualEffectView {
    weak var solid: NSView?  // under everything: shown for Settings > Appearance > Solid bubbles
    private var grab: NSPoint?, start = NSPoint.zero, dragged = false  // the mouse, from the overlay's corner, while dragging
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        return v is NSTextView || (v as? NSTextField)?.isEditable == true || v is PickRow || v is NSSegmentedControl ? v : self  // the typing area keeps its clicks; so do the panel's rows
    }
    // Moved by hand, not performDrag: that moves only this window, and the others lag behind until windowDidMove.
    override func mouseDown(with e: NSEvent) {
        (start, dragged) = (NSEvent.mouseLocation, false)
        guard !UserDefaults.standard.bool(forKey: "locked"), let app = NSApp.delegate as? App else { return }
        grab = NSPoint(x: start.x - app.anchor.x, y: start.y - app.anchor.y)
    }
    override func mouseDragged(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        guard let grab, let app = NSApp.delegate as? App, dragged || hypot(m.x - start.x, m.y - start.y) > 3 else { return }  // a click wobbles
        dragged = true
        app.anchor = NSPoint(x: m.x - grab.x, y: m.y - grab.y)
        app.layout()
    }
    override func mouseUp(with e: NSEvent) {  // a click (not a drag) on the chat bar's ≡ opens rooms and DMs
        grab = nil
        guard !dragged, let app = NSApp.delegate as? App, window === app.input,
              app.field.convert(e.locationInWindow, from: nil).x < 0 else { return }  // anywhere left of the typing: not just the icon
        app.showSwitcher()
    }
}

/// A count in a red dot, white digits: unread DMs, by the menu bar icon, on the chat bar's ≡ and in the rooms and DMs
/// panel. `h`: how tall.
func badge(_ n: Int, color: NSColor = .systemRed, height h: CGFloat = 15) -> NSImage {
    let text = NSAttributedString(string: n > 99 ? "99+" : "\(n)", attributes: [.font: NSFont.systemFont(ofSize: h * 2 / 3, weight: .bold), .foregroundColor: NSColor.white])
    let size = text.size(), w = max(h, ceil(size.width) + h / 2)
    return NSImage(size: NSSize(width: w, height: h), flipped: false) { r in
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: h / 2, yRadius: h / 2).fill()
        text.draw(at: NSPoint(x: (w - size.width) / 2, y: (h - size.height) / 2))
        return true
    }
}

func pill(_ content: NSView) -> Bubble {
    let v = Bubble()
    v.material = .hudWindow
    v.blendingMode = .behindWindow
    v.state = .active
    v.wantsLayer = true
    v.layer?.cornerRadius = 9
    v.layer?.masksToBounds = true
    let solid = NSView(frame: v.bounds)
    solid.autoresizingMask = [.width, .height]
    solid.wantsLayer = true
    v.addSubview(solid)
    v.solid = solid
    content.translatesAutoresizingMaskIntoConstraints = false
    v.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
        content.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
        content.topAnchor.constraint(equalTo: v.topAnchor, constant: 5),
        content.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -5),
    ])
    applyLook(v)
    return v
}

/// Settings > Appearance > Solid bubbles, for every bubble in `v` (a new row, or a whole window), in the theme's shade.
func applyLook(_ v: NSView) {
    if let b = v as? Bubble {
        b.solid?.isHidden = !UserDefaults.standard.bool(forKey: "opaque")
        b.solid?.layer?.backgroundColor = NSColor(white: overlayLight ? 0.94 : 0.15, alpha: 1).cgColor
    }
    v.subviews.forEach(applyLook)
}

/// Settings > Appearance > Theme: the overlay dark (the default), light, or as macOS is set (nil).
var overlayAppearance: NSAppearance? {
    switch UserDefaults.standard.string(forKey: "theme") {
    case "light": return NSAppearance(named: .aqua)
    case "auto": return nil
    default: return NSAppearance(named: .darkAqua)
    }
}
var overlayLight: Bool { (overlayAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .aqua }

/// Settings > Appearance > Animation: slide (the default), fade or none, whatever macOS's Reduce motion says.
var animStyle: String { UserDefaults.standard.string(forKey: "animation") ?? "slide" }
var animates: Bool { animStyle != "none" && animLength > 0 }  // none, or a length of 0: messages show and hide at once, pings don't pulse
var animLength: Double { UserDefaults.standard.double(forKey: "animationLength") }  // seconds, Settings > Appearance

/// A layer that blurs whatever is behind its window, by `radius` points: Core Animation's backdrop layer, which menus
/// use. Unlike NSVisualEffectView it still blurs with Reduce transparency on, which turns those solid. Stacked, the
/// blurs add up (radii in quadrature).
// ponytail: private classes, looked up at run time; if a macOS drops them, the backdrop only dims
func blurLayer(_ radius: Double) -> CALayer? {
    let make = NSSelectorFromString("filterWithType:")
    guard let layer = (NSClassFromString("CABackdropLayer") as? CALayer.Type)?.init(),
          let filters = NSClassFromString("CAFilter") as? NSObject.Type, filters.responds(to: make),
          let blur = filters.perform(make, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else { return nil }
    layer.setValue(true, forKey: "windowServerAware")  // what's behind the window, not just this layer's siblings
    blur.setValue(radius, forKey: "inputRadius")
    layer.filters = [blur]
    return layer
}

/// How opaque layer k of n (outermost first) is at `u` of the way in from the outer edge (0) to the chat (1): each
/// fades in over its own nth, smoothly, so the blur grows step by step with no edge between steps.
func fadeIn(_ u: Double, _ k: Int, _ n: Int) -> Double {
    let t = min(max(u * Double(n) - Double(k), 0), 1)
    return t * t * (3 - 2 * t)
}

/// The mask for layer k of n (blur steps; the dim is 0 of 1) around the chat, `fade` points wide. Its middle pixel
/// stands for the chat and stretches to its size (contentsCenter), so one mask fits any chat size.
func fadeMask(_ k: Int, _ n: Int, fade: Int) -> CALayer {
    let side = 2 * fade + 1
    var px = [UInt8](repeating: 0, count: side * side * 2)  // gray and alpha, premultiplied
    for j in 0..<side { for i in 0..<side {
        let a = UInt8((fadeIn(1 - hypot(Double(i - fade), Double(j - fade)) / Double(fade), k, n) * 255).rounded())
        (px[(j * side + i) * 2], px[(j * side + i) * 2 + 1]) = (a, a)
    }}
    let m = CALayer()
    m.contents = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 16, bytesPerRow: side * 2,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    m.contentsScale = 1  // a pixel a point
    m.contentsCenter = CGRect(x: CGFloat(fade) / CGFloat(side), y: CGFloat(fade) / CGFloat(side), width: 1 / CGFloat(side), height: 1 / CGFloat(side))
    return m
}

/// /ping: "ana has pinged you" pulses three times at the top of every screen. Click-through, over everything.
func flashPing(_ text: String) {
    for screen in NSScreen.screens {
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.contentView = pingView(text, top: screen.frame.maxY - screen.visibleFrame.maxY + 16)  // below the menu bar
        w.alphaValue = animates ? 0 : 1
        w.orderFrontRegardless()
        func pulse(_ left: Int) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; w.animator().alphaValue = 1 }) {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; w.animator().alphaValue = 0 }) { left > 1 ? pulse(left - 1) : w.close() }
            }
        }
        if animates { pulse(3) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 1.65) { w.close() } }  // as long, held still
    }
}

/// A tag saying who pinged, `top` points down, centered.
func pingView(_ text: String, top: CGFloat) -> NSView {
    let v = NSView(), tag = NSView(), label = NSTextField(labelWithString: text)
    tag.wantsLayer = true
    tag.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
    tag.layer?.cornerRadius = 9
    label.font = .boldSystemFont(ofSize: 14)
    label.textColor = .white
    for x in [tag, label] { x.translatesAutoresizingMaskIntoConstraints = false }
    tag.addSubview(label)
    v.addSubview(tag)
    NSLayoutConstraint.activate([
        label.leadingAnchor.constraint(equalTo: tag.leadingAnchor, constant: 12),
        label.trailingAnchor.constraint(equalTo: tag.trailingAnchor, constant: -12),
        label.topAnchor.constraint(equalTo: tag.topAnchor, constant: 5),
        label.bottomAnchor.constraint(equalTo: tag.bottomAnchor, constant: -5),
        tag.centerXAnchor.constraint(equalTo: v.centerXAnchor),
        tag.topAnchor.constraint(equalTo: v.topAnchor, constant: top),
    ])
    return v
}

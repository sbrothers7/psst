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
        appearance = NSAppearance(named: .darkAqua)
    }

    /// A menu bar app has no Edit menu, so ⌘Q and the edit shortcuts are wired by hand.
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

/// Blurred bubble. Dragging it moves the overlay unless locked; right-click shows its menu.
final class Flipped: NSView { override var isFlipped: Bool { true } }  // top-down scroll content
final class Row: NSView {  // a feed row, kept in time order
    var ts = 0.0, shownAt = 0.0, keep = false  // when it arrived (see fade); keep: never fades
    var msg: Msg?, text = ""  // the message shown and its text as sent: to reply to, react to, vote in
    weak var col: NSStackView?  // name, bubble, then its reactions
    weak var reacts: NSTextField?
    var key: String { "\(ts) \(msg?.from ?? "")" }  // what a reaction or vote names (Msg.re)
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

/// Settings > Chat > Size: how big messages, the chat bar and the guide are. 1 = normal. Text and widths scale with it.
var uiScale: CGFloat {
    let s = UserDefaults.standard.double(forKey: "scale")
    return s == 0 ? 1 : min(max(CGFloat(s), 0.7), 1.6)
}
var barWidth: CGFloat { 380 * uiScale }  // the chat bar, and the feed column above it

final class Bubble: NSVisualEffectView {
    private var grab: NSPoint?  // the mouse, from the overlay's corner, while dragging
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        return v is NSTextView || (v as? NSTextField)?.isEditable == true ? v : self  // the typing area keeps its clicks
    }
    // Moved by hand, not performDrag: that moves only this window, and the others lag behind until windowDidMove.
    override func mouseDown(with e: NSEvent) {
        guard !UserDefaults.standard.bool(forKey: "locked"), let app = NSApp.delegate as? App else { return }
        let m = NSEvent.mouseLocation
        grab = NSPoint(x: m.x - app.anchor.x, y: m.y - app.anchor.y)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let grab, let app = NSApp.delegate as? App else { return }
        let m = NSEvent.mouseLocation
        app.anchor = NSPoint(x: m.x - grab.x, y: m.y - grab.y)
        app.layout()
    }
    override func mouseUp(with e: NSEvent) { grab = nil }
}

func pill(_ content: NSView) -> Bubble {
    let v = Bubble()
    v.material = .hudWindow
    v.blendingMode = .behindWindow
    v.state = .active
    v.wantsLayer = true
    v.layer?.cornerRadius = 9
    v.layer?.masksToBounds = true
    content.translatesAutoresizingMaskIntoConstraints = false
    v.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
        content.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
        content.topAnchor.constraint(equalTo: v.topAnchor, constant: 5),
        content.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -5),
    ])
    return v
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
        w.alphaValue = 0
        w.orderFrontRegardless()
        func pulse(_ left: Int) {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; w.animator().alphaValue = 1 }) {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.35; w.animator().alphaValue = 0 }) { left > 1 ? pulse(left - 1) : w.close() }
            }
        }
        pulse(3)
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

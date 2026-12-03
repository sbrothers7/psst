import AppKit

/// A row in the rooms and DMs panel: a click anywhere on it, labels included, goes there. Lit under the mouse or arrows.
final class PickRow: NSView {
    var pick: () -> Void = {}
    var current = false { didSet { shade() } }  // the room or DM I'm in
    var lit = false { didSet { shade() } }
    func shade() {
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.backgroundColor = NSColor(white: overlayLight ? 0 : 1, alpha: lit ? 0.14 : current ? 0.07 : 0).cgColor
    }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }  // the panel never becomes key
    override func hitTest(_ p: NSPoint) -> NSView? { !isHidden && frame.contains(p) ? self : nil }
    override func mouseDown(with e: NSEvent) {}  // a click, not a drag of the overlay
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { pick() } }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }
    override func mouseEntered(with e: NSEvent) { lit = true }
    override func mouseExited(with e: NSEvent) { lit = false }
}

/// The DMs | Rooms toggle on top of the panel.
final class Toggle: NSSegmentedControl { override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true } }

extension App {
    // MARK: Rooms and DMs panel

    /// The chat bar's ≡: a panel over the chat, DMs or rooms (the toggle on top), each with its latest message and a
    /// count of what's new. Again, or Esc: closed.
    func showSwitcher() {
        if switcherAt != .null { return closeSwitcher() }
        switchDMs = room.hasPrefix("@")
        hints.orderOut(nil)
        drawSwitcher(opening: true)
    }

    /// The DMs: everyone I have one with, waiting ones included, newest first.
    func dmPeople() -> [String] {
        let kept = savedDMs.compactMap { $0.m.from == $0.me ? $0.m.text : $0.m.from }  // the other one in each
        let people = Set(kept + pendingDMs.map(\.to) + unread.keys.filter { $0.hasPrefix("@") }.map { String($0.dropFirst()) }
                         + (room.hasPrefix("@") ? [String(room.dropFirst())] : []))
        return people.subtracting([me]).subtracting(blocked).sorted { a, b in
            let (x, y) = (latest("@" + a)?.ts ?? 0, latest("@" + b)?.ts ?? 0)
            return x != y ? x > y : shown(a).lowercased() < shown(b).lowercased()
        }
    }

    /// The newest message shown in room or DM `r`, as "who: text" (its last line: a reply's own words, not the quote).
    func latest(_ r: String) -> (line: String, ts: Double)? {
        guard let row = stack.arrangedSubviews.last(where: { ($0 as? Row).map { $0.room == r && !$0.text.isEmpty } ?? false }) as? Row
        else { return nil }
        let who = row.msg?.from ?? me  // no message: one of mine waiting to send
        return ((who == me ? "you" : shown(who)) + ": " + (row.text.split(separator: "\n").last.map(String.init) ?? ""), row.ts)
    }

    func drawSwitcher(opening: Bool = false) {
        let s = uiScale, p = switcher ?? {
            let p = Panel(NSRect(x: 0, y: 0, width: barWidth, height: 100))
            p.canKey = false  // clicking it leaves the chat bar typing
            switcher = p
            return p
        }()
        let dms = dmPeople(), rs = ["public"] + rooms.subtracting(["public"]).sorted(), list_ = switchDMs ? dms.map { "@" + $0 } : rs
        let drawn = "\(switchDMs) \(room) \(list_.map { "\($0) \(unread[$0] ?? 0) \(latest($0)?.line ?? "")" }) \(roster)"
        if !opening, drawn == switchDrawn { return }  // the feed changed (see fitFeed), but nothing here did
        switchDrawn = drawn
        switchRooms = list_
        if opening { switchPick = switchRooms.firstIndex(of: room) ?? 0 }
        switchPick = min(switchPick, max(switchRooms.count - 1, 0))
        func count(_ dm: Bool) -> String {
            let n = unread.filter { $0.key.hasPrefix("@") == dm }.values.reduce(0, +)
            return (dm ? "DMs" : "Rooms") + (n > 0 ? " · \(n)" : "")
        }
        let tabs = Toggle(labels: [count(true), count(false)], trackingMode: .selectOne, target: self, action: #selector(switchTab(_:)))
        tabs.selectedSegment = switchDMs ? 0 : 1
        tabs.segmentDistribution = .fillEqually
        tabs.font = .systemFont(ofSize: 12 * s)

        let list = NSStackView()
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 2
        let pics = switchDMs ? Dictionary(uniqueKeysWithValues: dms.compactMap { who in
            self.pics[who].flatMap { avatarImage($0, name: who, color: nameColor(who, colorOf(who)), side: 26 * s) }.map { (who, $0) } }) : [:]
        for (i, r) in switchRooms.enumerated() {
            let who = String(r.dropFirst()), dm = r.hasPrefix("@")
            let title = NSMutableAttributedString(string: dm ? shown(who) : "#" + r, attributes: [.font: NSFont.systemFont(ofSize: 13 * s, weight: .semibold),
                .foregroundColor: dm ? readable(nameColor(who, colorOf(who))) : NSColor.labelColor])
            if dm, roster.contains(who) { title.append(NSAttributedString(string: " ●", attributes: [.font: NSFont.systemFont(ofSize: 9 * s), .foregroundColor: NSColor.systemGreen])) }
            let name = NSTextField(labelWithAttributedString: title), last = NSTextField(labelWithString: latest(r)?.line ?? "no messages yet")
            last.font = .systemFont(ofSize: 11 * s)
            last.textColor = .secondaryLabelColor
            for l in [name, last] {  // long ones end in …, leaving room for the count
                (l.lineBreakMode, l.maximumNumberOfLines) = (.byTruncatingTail, 1)
                l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            }
            let text = NSStackView(views: [name, last])
            (text.orientation, text.alignment, text.spacing) = (.vertical, .leading, 1)
            text.setHuggingPriority(.init(1), for: .horizontal)  // takes the width: the count sits at the right edge
            var views: [NSView] = [text]
            if !pics.isEmpty {  // pictures line up; someone without one gets the space
                let v = NSImageView(image: pics[who] ?? NSImage())
                v.widthAnchor.constraint(equalToConstant: 26 * s).isActive = true
                v.heightAnchor.constraint(equalToConstant: 26 * s).isActive = true
                views.insert(v, at: 0)
            }
            if let n = unread[r], n > 0 {  // red for a DM, as by the menu bar icon; grey for a room
                let b = NSImageView(image: badge(n, color: dm ? .systemRed : .systemGray))
                b.setContentHuggingPriority(.required, for: .horizontal)
                b.setContentCompressionResistancePriority(.required, for: .horizontal)
                views.append(b)
            }
            let line = NSStackView(views: views)
            (line.spacing, line.alignment) = (8 * s, .centerY)
            line.edgeInsets = NSEdgeInsets(top: 5, left: 6, bottom: 5, right: 8)
            line.translatesAutoresizingMaskIntoConstraints = false
            let row = PickRow()
            row.addSubview(line)
            NSLayoutConstraint.activate([line.topAnchor.constraint(equalTo: row.topAnchor), line.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                                         line.leadingAnchor.constraint(equalTo: row.leadingAnchor), line.trailingAnchor.constraint(equalTo: row.trailingAnchor)])
            (row.current, row.lit) = (r == room, switchKeyed && i == switchPick)
            row.pick = { [weak self] in self?.switchTo(r) }
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        if switchRooms.isEmpty {
            let none = NSTextField(labelWithString: "No DMs yet. /dm [username] starts one")
            none.font = .systemFont(ofSize: 12 * s)
            none.textColor = .secondaryLabelColor
            list.addArrangedSubview(none)
        }
        switchList = list

        let w = barWidth - 20, tabsH = ceil(tabs.fittingSize.height), doc = Flipped()
        list.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(list)
        NSLayoutConstraint.activate([list.topAnchor.constraint(equalTo: doc.topAnchor), list.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
                                     list.widthAnchor.constraint(equalToConstant: w)])
        let full = ceil(list.fittingSize.height), listH = min(full, 320 - tabsH - 16)  // the chat's height at most; then it scrolls
        doc.frame = NSRect(x: 0, y: 0, width: w, height: full)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: tabsH + 6, width: w, height: listH))
        (scroll.documentView, scroll.drawsBackground, scroll.contentView.drawsBackground) = (doc, false, false)
        (scroll.hasVerticalScroller, scroll.scrollerStyle, scroll.verticalScrollElasticity) = (full > listH, .overlay, .none)
        tabs.frame = NSRect(x: 0, y: 0, width: w, height: tabsH)
        let box = Flipped()
        box.addSubview(tabs)
        box.addSubview(scroll)
        let bg = pill(box)
        bg.frame = p.contentView!.bounds
        bg.autoresizingMask = [.width, .height]
        p.contentView!.subviews.forEach { $0.removeFromSuperview() }
        p.contentView!.addSubview(bg)

        let to = NSRect(x: input.frame.minX, y: input.frame.maxY + 4, width: barWidth, height: tabsH + 6 + listH + 10)
        let wasOpen = switcherAt != .null
        switcherAt = to
        switchMoves += 1  // a close still going leaves it be
        if !wasOpen { p.setFrame(NSRect(origin: to.origin, size: NSSize(width: to.width, height: min(to.height, tabsH + 10))), display: false) }
        if !wasOpen { p.alphaValue = 0 }
        p.showHere()
        placeBackdrop()
        NSAnimationContext.runAnimationGroup { c in  // up out of the chat bar, the chat fading under it
            (c.duration, c.timingFunction) = (animates ? animLength * 0.7 : 0, CAMediaTimingFunction(name: .easeOut))
            p.animator().setFrame(to, display: true)
            p.animator().alphaValue = 1
            feed.animator().alphaValue = 0
        }
    }

    /// Back down into the chat bar, the chat coming back.
    func closeSwitcher() {
        guard let p = switcher, switcherAt != .null else { return }
        switcherAt = .null
        switchKeyed = false
        switchMoves += 1
        let move = switchMoves, to = NSRect(x: p.frame.minX, y: p.frame.minY, width: p.frame.width, height: min(p.frame.height, 40))
        NSAnimationContext.runAnimationGroup({ c in
            (c.duration, c.timingFunction) = (animates ? animLength * 0.7 : 0, CAMediaTimingFunction(name: .easeIn))
            p.animator().setFrame(to, display: true)
            p.animator().alphaValue = 0
            feed.animator().alphaValue = 1
        }) { [weak self] in
            guard let self, move == self.switchMoves else { return }  // opened again meanwhile
            p.orderOut(nil)
            self.placeBackdrop()
            self.updateHints()  // the guide, if it was showing
        }
    }

    @objc func switchTab(_ t: NSSegmentedControl) {
        switchDMs = t.selectedSegment == 0
        switchPick = 0
        drawSwitcher()
    }

    func switchTo(_ r: String) {
        closeSwitcher()
        go(to: r)
        input.makeFirstResponder(field)
    }

    /// The chat bar's keys while the panel is open: ↑ ↓ pick, Enter goes, Tab the other list, Esc closes. nil: not one.
    func switcherKey(_ sel: Selector) -> Bool? {
        guard switcherAt != .null else { return nil }
        let n = switchRooms.count
        switch sel {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            guard n > 0 else { return true }
            switchPick = switchKeyed ? (switchPick + (sel == #selector(NSResponder.moveUp(_:)) ? n - 1 : 1)) % n : switchPick
            switchKeyed = true
            for (i, v) in (switchList?.arrangedSubviews ?? []).enumerated() { (v as? PickRow)?.lit = i == switchPick }
            if let v = switchList?.arrangedSubviews[switchPick] { v.scrollToVisible(v.bounds) }
        case #selector(NSResponder.insertNewline(_:)): if switchRooms.indices.contains(switchPick) { switchTo(switchRooms[switchPick]) }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            switchDMs.toggle()
            switchPick = 0
            drawSwitcher()
        case #selector(NSResponder.cancelOperation(_:)): closeSwitcher()
        default: return nil
        }
        return true
    }
}

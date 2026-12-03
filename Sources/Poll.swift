import AppKit

// MARK: - Polls
//
// /poll lunch 10m "Where to eat?" pizza tacos. A poll is a message with kind "poll"; votes and its creator's "close"
// are messages naming it (re), sealed like any other in a private room. The host's clock stamps them all, so every Mac
// agrees which votes came in before it closed. Everyone in the room who hasn't voted gets its window, top right;
// once it closes, everyone gets the results there for a minute.

struct Poll {
    var name: String, question: String, options: [String]
    var from: String, room: String, ts: Double
    var ends: Double  // host time it closes: ts + how long it's open, or when its creator closed it
    var done = false  // its results were shown
    func open(at t: Double) -> Bool { t < ends }
}

/// "30s", "10m", "2h", or plain minutes, in seconds. nil if it isn't one.
func seconds(_ s: String) -> Int? {
    let s = s.lowercased()
    guard s.range(of: #"^\d{1,5}[smh]?$"#, options: .regularExpression) != nil else { return nil }
    let unit = ["s": 1, "m": 60, "h": 3600][String(s.last!)]
    return Int(unit == nil ? s : String(s.dropLast()))! * (unit ?? 60)
}

/// /poll lunch 10m "Where to eat?" pizza "fish tacos": a name, how long it stays open (5 minutes if left out; 10 s to
/// 24 h), the question, then 2 to 9 options. nil if something doesn't fit.
func pollArgs(_ s: String) -> (name: String, seconds: Int, question: String, options: [String])? {
    var w = quotedWords(s)
    guard w.count >= 4 else { return nil }
    let name = clean(w.removeFirst(), lower: true), t = seconds(w[0])
    if t != nil { w.removeFirst() }
    let open = t ?? 300
    guard !name.isEmpty, (10...86400).contains(open), (3...10).contains(w.count), w[0].count <= 150,
          w.dropFirst().allSatisfy({ $0.count <= 60 }), ([name, "\(open)"] + w).joined(separator: "\n").count <= maxText else { return nil }
    return (name, open, w[0], Array(w.dropFirst()))
}

/// A poll as sent: name, seconds open, question, then the options, one per line.
func parsePoll(_ text: String, from: String, room: String, ts: Double) -> Poll? {
    let w = text.components(separatedBy: "\n")
    guard (5...12).contains(w.count), let t = Double(w[1]) else { return nil }
    return Poll(name: w[0], question: w[2], options: Array(w[3...]), from: from, room: room, ts: ts, ends: ts + min(max(t, 10), 86400))
}

/// "4:05" left, or "1h 20m" for an hour or more.
func timeLeft(_ s: Double) -> String {
    let t = max(0, Int(s.rounded(.up)))
    return t >= 3600 ? "\(t / 3600)h \(t % 3600 / 60)m" : "\(t / 60):" + String(format: "%02d", t % 60)
}

func pollCounts(_ p: Poll, _ votes: [String: Int]) -> [Int] { p.options.indices.map { i in votes.values.filter { $0 == i + 1 }.count } }

/// Takes the click itself, whatever inside it was under the mouse.
class Tap: NSView {
    var onClick: (() -> Void)?
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) != nil ? self : nil }
    override func mouseDown(with e: NSEvent) { onClick?() }
}

/// An option: a bar as wide as its share of the votes, mine in the accent color.
final class PollBar: Tap {
    var share = 0.0, mine = false
    override func draw(_ r: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        bounds.fill()
        (mine ? NSColor.controlAccentColor.withAlphaComponent(0.6) : NSColor.labelColor.withAlphaComponent(0.2)).setFill()
        NSRect(x: 0, y: 0, width: bounds.width * share, height: bounds.height).fill()
    }
}

final class PollPanel: Panel {
    var until = Date.distantFuture  // results: it closes itself then
    weak var sub: NSTextField?      // whose poll, and the time left
}

extension App {
    /// A poll, opened: a note in the feed; its window for me unless I've voted (a replay brings my vote right after).
    func gotPoll(_ m: Msg, _ p: Poll, key: String) {
        polls[key] = p
        lastPoll[p.room] = key
        startPollTimer()
        guard p.open(at: Date().timeIntervalSince1970) else { polls[key]?.done = true; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.votes[key]?[self.me] == nil, self.polls[key]?.done == false else { return }
            self.showPoll(key)
        }
    }

    /// Its creator closed it: votes after this don't count.
    func gotClose(_ key: String, from: String, at ts: Double) {
        guard let p = polls[key], p.from == from, p.open(at: ts) else { return }
        polls[key]?.ends = ts
        pollEnded(key)
    }

    /// Closed or out of time: the results for a minute, for everyone in the room. Older than that (a replay): nothing.
    func pollEnded(_ key: String) {
        guard let p = polls[key], !p.done else { return }
        polls[key]?.done = true
        // ponytail: this Mac's clock against the host's; Macs set their time from the network, so they're within a second.
        let since = Date().timeIntervalSince1970 - p.ends
        guard since < 60 else { return closePollWindow(key) }
        showPoll(key, for: 60 - since)
    }

    /// Each second: the time left, closing on time, results going after their minute. Stops once nothing needs it.
    func startPollTimer() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tickPolls() }
        pollTimer?.tolerance = 0.2
    }

    func tickPolls() {
        let now = Date().timeIntervalSince1970
        for (key, p) in polls where !p.done && !p.open(at: now) { pollEnded(key) }
        for (key, w) in pollWindows {
            if w.until <= Date() { closePollWindow(key) }
            else if let p = polls[key], p.open(at: now) { w.sub?.stringValue = pollSub(p, key, now: now) }
        }
        if pollWindows.isEmpty, polls.values.allSatisfy(\.done) { pollTimer?.invalidate(); pollTimer = nil }
    }

    func vote(_ key: String, _ n: Int) {
        guard let p = polls[key] else { return }
        say("\(n)", in: p.room, kind: "vote", re: key)
        closePollWindow(key)  // voted: it goes; /poll [name] brings it back
    }

    /// The poll's window: while it's open, the options to click; after, the results, which close themselves after
    /// `seconds` (a minute if not given).
    func showPoll(_ key: String, for seconds: Double? = nil) {
        guard let p = polls[key] else { return }
        let w = pollWindows[key] ?? {
            let w = PollPanel(NSRect(x: 0, y: 0, width: 280 * uiScale, height: 100))
            w.canKey = false  // clicking it leaves the chat bar typing
            let bg = NSVisualEffectView()
            bg.material = .hudWindow
            bg.blendingMode = .behindWindow
            bg.state = .active
            bg.wantsLayer = true
            bg.layer?.cornerRadius = 6
            bg.layer?.masksToBounds = true
            w.contentView = bg
            pollWindows[key] = w
            return w
        }()
        w.until = p.open(at: Date().timeIntervalSince1970) ? .distantFuture : Date().addingTimeInterval(seconds ?? 60)
        drawPoll(key)
        w.showHere()
        startPollTimer()
    }

    func closePollWindow(_ key: String) {
        pollWindows.removeValue(forKey: key)?.close()
        layoutPolls()
    }

    /// "lunch · ana · 4:05 left · 3 votes"
    func pollSub(_ p: Poll, _ key: String, now: Double) -> String {
        let n = votes[key]?.values.filter { p.options.indices.contains($0 - 1) }.count ?? 0
        return [p.name + (p.room == "public" ? "" : p.room.hasPrefix("@") ? " in a DM" : " in #\(p.room)"), shown(p.from),
                p.open(at: now) ? timeLeft(p.ends - now) + " left" : "closed", "\(n) vote" + (n == 1 ? "" : "s")].joined(separator: " · ")
    }

    /// (Re)builds a poll's window for its current counts.
    func drawPoll(_ key: String) {
        guard let w = pollWindows[key], let bg = w.contentView, let p = polls[key] else { return }
        let s = uiScale, inner = 256 * s, now = Date().timeIntervalSince1970, open = p.open(at: now), mine = votes[key]?[me]
        let counts = pollCounts(p, votes[key] ?? [:]), total = counts.reduce(0, +), top = counts.max() ?? 0
        let hidden = open && mine == nil  // no results until I vote, so they don't sway me
        func text(_ t: String, size: CGFloat, weight: NSFont.Weight = .regular, dim: Bool = false) -> NSTextField {
            let l = Plain(wrappingLabelWithString: t)
            l.font = .systemFont(ofSize: size * s, weight: weight)
            l.textColor = dim ? .secondaryLabelColor : .labelColor
            l.preferredMaxLayoutWidth = inner
            return l
        }
        let title = text("📊 " + p.question, size: 13, weight: .semibold)
        title.preferredMaxLayoutWidth = inner - 22 * s
        let x = Tap(), xmark = NSImageView(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")!)
        xmark.contentTintColor = .secondaryLabelColor
        xmark.frame = NSRect(x: 0, y: 0, width: 14 * s, height: 14 * s)
        x.addSubview(xmark)
        x.onClick = { [weak self] in self?.closePollWindow(key) }
        let head = NSStackView(views: [title, x])
        head.alignment = .top
        title.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let sub = text(pollSub(p, key, now: now), size: 11, dim: true)
        w.sub = sub
        var views: [NSView] = [head, sub]
        for (i, o) in p.options.enumerated() {
            let bar = PollBar()
            bar.share = total == 0 || hidden ? 0 : Double(counts[i]) / Double(total)
            bar.mine = mine == i + 1
            bar.wantsLayer = true
            bar.layer?.cornerRadius = 3
            bar.layer?.masksToBounds = true
            if open { bar.onClick = { [weak self] in self?.vote(key, i + 1) } }
            let name = Plain(labelWithString: o), count = Plain(labelWithString: hidden ? "" : "\(counts[i])" + (bar.mine ? " ✓" : ""))
            name.font = .systemFont(ofSize: 12 * s, weight: !open && top > 0 && counts[i] == top ? .bold : .regular)  // the winner
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            count.font = .monospacedDigitSystemFont(ofSize: 12 * s, weight: .regular)
            count.textColor = .secondaryLabelColor
            for v in [name, count] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
            NSLayoutConstraint.activate([
                name.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8 * s),
                name.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                count.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8 * s),
                count.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                name.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -8 * s),
                bar.heightAnchor.constraint(equalToConstant: 24 * s),
                bar.widthAnchor.constraint(equalToConstant: inner),
            ])
            views.append(bar)
        }
        if open {
            let how = mine == nil ? "click an option to vote and see the results" : "you voted; click another to change it"
            views.append(text(how + (p.from == me ? " · /poll \(p.name) close ends it" : ""), size: 11, dim: true))
        }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6 * s
        stack.setCustomSpacing(10 * s, after: sub)
        stack.edgeInsets = NSEdgeInsets(top: 10 * s, left: 12 * s, bottom: 10 * s, right: 12 * s)
        stack.translatesAutoresizingMaskIntoConstraints = false
        head.widthAnchor.constraint(equalToConstant: inner).isActive = true
        x.widthAnchor.constraint(equalToConstant: 14 * s).isActive = true
        x.heightAnchor.constraint(equalToConstant: 14 * s).isActive = true
        bg.subviews.forEach { $0.removeFromSuperview() }
        bg.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bg.leadingAnchor), stack.trailingAnchor.constraint(equalTo: bg.trailingAnchor),
            stack.topAnchor.constraint(equalTo: bg.topAnchor), stack.bottomAnchor.constraint(equalTo: bg.bottomAnchor),
        ])
        w.setContentSize(stack.fittingSize)
        layoutPolls()
    }

    /// Poll windows stack down from the top right of the screen, oldest first.
    func layoutPolls() {
        guard let f = NSScreen.main?.visibleFrame else { return }
        var top = f.maxY - 12
        for w in pollWindows.sorted(by: { (polls[$0.key]?.ts ?? 0) < (polls[$1.key]?.ts ?? 0) }).map(\.value) {
            w.setFrameOrigin(NSPoint(x: f.maxX - w.frame.width - 12, y: top - w.frame.height))
            top -= w.frame.height + 8
        }
    }

    /// /poll: the room's latest. /poll [name]: that one. /poll [name] close: its creator ends it. Otherwise a new one.
    /// Returns what to tell the user, if anything.
    func pollCommand(_ arg: String) -> String? {
        let w = quotedWords(arg), now = Date().timeIntervalSince1970
        func rank(_ p: Poll) -> (Int, Double) { (p.room == room ? 1 : 0, p.ts) }  // this room's first, newest first
        func find(_ n: String) -> String? { polls.filter { $0.value.name == clean(n, lower: true) }.max { rank($0.value) < rank($1.value) }?.key }
        if w.count <= 2, w.count < 2 || w[1].lowercased() == "close" {
            guard let key = w.isEmpty ? lastPoll[room] : find(w[0]), let p = polls[key]
            else { return w.isEmpty ? "no poll in #\(room) yet. /poll [name] [duration] \"question\" option option" : "no poll named \(w[0])" }
            guard w.count == 2 else { showPoll(key); return nil }
            guard p.from == me else { return "only \(shown(p.from)) can close \(p.name)" }
            guard p.open(at: now) else { return "\(p.name) is already closed" }
            say(p.name, in: p.room, kind: "close", re: key)
            return nil
        }
        guard let a = pollArgs(arg) else { return "/poll [name] [duration: 30s, 10m, 2h] \"question\" then 2 to 9 options; quote ones with spaces" }
        if polls.values.contains(where: { $0.name == a.name && $0.room == room && $0.open(at: now) }) { return "\(a.name) is still open here; pick another name" }
        say(([a.name, "\(a.seconds)", emojify(a.question)] + a.options.map(emojify)).joined(separator: "\n"), in: room, kind: "poll")
        return nil
    }
}

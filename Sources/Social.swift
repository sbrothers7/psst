import AppKit

// MARK: - Direct messages, replies, reactions, /undo, unread counts, friend alerts
//
// Reactions and polls (see Poll.swift) are ordinary messages with a `kind`: private rooms seal them like any other, and the
// host keeps them in history like any other, so whoever joins or reconnects ends up with the same counts.
// A reply is plain text whose first line quotes what it answers ("> ana: lunch?"), so an older Psst still reads it.

let reactEmoji = ["👍", "❤️", "😂", "😮", "😢"]

/// A message someone else sent: what a reply quotes and a reaction names.
typealias Said = (key: String, from: String, text: String, room: String)

/// Words as typed, quotes keeping several together: `"Lunch today?" pizza "fish tacos"`.
func quotedWords(_ s: String) -> [String] {
    var out: [String] = [], word = "", quoted = false
    for ch in s {
        if "\"“”".contains(ch) { quoted.toggle(); if !quoted { out.append(word); word = "" }; continue }
        if ch == " ", !quoted { out.append(word); word = ""; continue }
        word.append(ch)
    }
    out.append(word)
    return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// "👍 2  ❤️ 1": each emoji on a message and how many chose it, most first.
func reactionLine(_ r: [String: String]) -> String {
    var counts: [String: Int] = [:]
    for e in r.values { counts[e, default: 0] += 1 }
    let order = counts.keys.sorted { a, b in counts[a]! != counts[b]! ? counts[a]! > counts[b]! : a < b }
    return order.map { "\($0) \(counts[$0]!)" }.joined(separator: "  ")
}

/// A reply's first line: who it answers and the start of what they said (not the quote they made themselves).
func quoteLine(_ from: String, _ text: String) -> String {
    let said = text.split(separator: "\n").first { !$0.hasPrefix("> ") }.map(String.init) ?? ""
    return "> \(from): " + (said.count > 50 ? said.prefix(49) + "…" : said)
}

/// One emoji, as /react takes: no words, no numbers.
func isEmoji(_ s: String) -> Bool {
    s.count == 1 && s.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.properties.generalCategory == .otherSymbol }
}

/// Friends who just came online: not on the last list, and away 2 minutes or more, so a Wi-Fi blip says nothing.
/// None on the first list after connecting, when everyone is new.
func cameOnline(_ friends: [String], was: Set<String>, now: Set<String>, left: [String: Date], at t: Date) -> [String] {
    guard !was.isEmpty else { return [] }
    return friends.filter { now.contains($0) && !was.contains($0) && t.timeIntervalSince(left[$0] ?? .distantPast) >= 120 }
}

/// A DM kept on disk as it arrived, still sealed. me: my name then (whose wrap it is); key: the sender's;
/// until: when its timer runs out, 0: kept.
struct SavedDM: Codable { var m: Msg, me: String, key: String, until: Double }

/// DM timers as /timer and Settings offer them: how it reads, what /timer takes, seconds (0: never).
let dmTimes: [(label: String, word: String, ttl: Double)] = [("1 hour", "1h", 3600), ("1 day", "1d", 86400), ("1 week", "1w", 604800),
                                                             ("4 weeks", "4w", 2_419_200), ("never", "never", 0)]
func timerText(_ ttl: Double) -> String {
    ttl == 0 ? "never disappear" : "disappear after " + (dmTimes.first { $0.ttl == ttl }?.label ?? String(format: "%.0f hours", ttl / 3600))
}

/// What a DM seals: its timer and when that was set, then the text. Each DM has one timer, the newest setting on either
/// Mac, and the host never sees it. No text: the timer changed.
func dmPayload(_ text: String, ttl: Double, at: Double) -> String { "\(ttl) \(at)\n" + text }
func dmParse(_ s: String) -> (ttl: Double, at: Double, text: String)? {
    guard let nl = s.firstIndex(of: "\n") else { return nil }
    let w = s[..<nl].split(separator: " ").compactMap { Double($0) }
    guard w.count == 2, (0...315_360_000).contains(w[0]), w[1].isFinite else { return nil }  // up to 10 years
    return (w[0], w[1], String(s[s.index(after: nl)...]))
}

/// The DMs whose timer hasn't run out, newest 1000.
// ponytail: the whole file is rewritten per DM; fine at 1000, an append-only log if that ever grows
func liveDMs(_ s: [SavedDM], at now: Double) -> [SavedDM] { Array(s.filter { $0.until == 0 || $0.until > now }.suffix(1000)) }

let dmFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Psst/dms.json")

extension App {
    /// Sends to room `r`: plain in public; in a private room sealed for the members whose key I trust; "@ana": a DM.
    func say(_ text: String, in r: String, kind: String? = nil, re: String? = nil) {
        if r.hasPrefix("@") {  // reactions, polls and edits travel as room messages, which a DM isn't
            if let problem = kind == nil ? sendDM(text, to: String(r.dropFirst())) : "that works in rooms, not DMs. /leave goes back" {
                show(problem, dim: true)
            }
            return
        }
        guard let line, kind == nil || !oldHost() else { return }
        let color = d.string(forKey: "color")
        guard r != "public" else { return line.send(Msg(t: "say", room: r, text: text, color: color, kind: kind, re: re)) }
        let to = (members[r] ?? [:]).filter { pins[$0.key] == $0.value }  // only people whose key we trust
        guard let sealed = seal(text, room: sealedRoom(r, kind: kind, re: re), from: me, to: to, with: identity)
        else { return show("couldn't encrypt that message", dim: true) }
        line.send(Msg(t: "say", room: r, ct: sealed.ct, wraps: sealed.wraps, color: color, kind: kind, re: re))
    }

    /// Polls, reactions, edits, /undo, /roll and /dm need a host on Psst 1.3 or later: an older one drops what they add,
    /// and they'd arrive as stray text, or not at all. true (and says so) if the host is older.
    func oldHost() -> Bool {
        guard hostVersion == nil else { return false }
        show("The host is on an older version of Psst and does not support this feature. Tell them to update the application.", dim: true)
        return true
    }

    /// A message's text as shown: swearing hidden if set, markdown, a reply's quote dimmed.
    func render(_ raw: String) -> NSAttributedString {
        let text = d.bool(forKey: "filter") ? censor(raw) : raw
        guard text.hasPrefix("> "), let nl = text.firstIndex(of: "\n") else { return markdown(text) }
        let out = NSMutableAttributedString(attributedString: styled("│ " + String(text[text.index(text.startIndex, offsetBy: 2)..<nl]) + "\n", dim: true))
        out.append(markdown(String(text[text.index(after: nl)...])))
        return out
    }

    /// A message, opened: reactions, votes and a poll's closing go on what they name; the rest is shown.
    func gotSay(_ m: Msg, _ raw: String) {
        let from = m.from ?? "?", r = m.room ?? "public", key = "\(m.ts ?? 0) \(from)", ts = m.ts ?? 0
        var text = raw
        switch m.kind {
        case "react", "vote", "close":
            guard let re = m.re else { return }
            if m.kind == "react" {
                let had = reactions[re]?[from]
                reactions[re, default: [:]][from] = had == text ? nil : text  // the same one again takes it back
            } else if m.kind == "close" { gotClose(re, from: from, at: ts) }
            else if let p = polls[re], p.open(at: ts), let n = Int(text), p.options.indices.contains(n - 1) {  // late votes don't count
                votes[re, default: [:]][from] = n
                if from == me { closePollWindow(re) }  // voted: it goes
            }
            return refresh(re)
        case "edit":  // new text for the sender's own plain message, where it is in the feed
            guard let re = m.re, let row = row(re), row.msg?.from == from, row.msg?.kind == nil, let col = row.col,
                  let label = col.arrangedSubviews.lazy.compactMap({ $0 as? Bubble }).first?.subviews.lazy.compactMap({ $0 as? NSTextField }).first
            else { return }
            let shown = NSMutableAttributedString(attributedString: render(text))
            shown.append(styled(" (edited)", dim: true))
            label.attributedStringValue = shown
            row.text = text
            if lastHeard[r]?.key == re { lastHeard[r]?.text = text }
            return fitFeed()
        case "poll":
            guard let p = parsePoll(text, from: from, room: r, ts: ts) else { return }
            text = "📊 " + p.question
            showMessage(m, text: styled(text + "  ·  /poll \(p.name)"), raw: text)
            gotPoll(m, p, key: key)
        default: showMessage(m, text: render(text), raw: text)
        }
        refresh(key)  // reactions that came first
        guard from != me else { myLast[r] = m.ts; return }
        lastHeard[r] = (key, from, text, r)
        if r != room { unread[r, default: 0] += 1 }
        if hints.isVisible { menu = nil; suggestions = []; hints.orderOut(nil) }  // don't cover it; typing brings the guide back
        if myStatus != 1, d.bool(forKey: "mentionSound"), mentions(text, [me] + [nicks[r]?[me]].compactMap { $0 }) || text.hasPrefix("> \(me):") {
            NSSound(named: "Glass")?.play()
        }
    }

    /// /undo, from anyone in the room: their message goes from every screen.
    func gotUnsay(_ m: Msg) {
        let from = m.from ?? "?", r = m.room ?? "public", key = "\(m.ts ?? 0) \(from)"
        if let row = row(key) { drop(row) }
        if from == me, myLast[r] == m.ts { myLast[r] = nil }
        if lastHeard[r]?.key == key { lastHeard[r] = nil }
        if lastPoll[r] == key { lastPoll[r] = nil }
        polls[key] = nil
        closePollWindow(key)
        reactions[key] = nil
    }

    func row(_ key: String) -> Row? { stack.arrangedSubviews.lazy.compactMap { $0 as? Row }.first { $0.key == key } }

    /// Brings a message up to date: its reactions, or a poll's window.
    func refresh(_ key: String) {
        if polls[key] != nil { drawPoll(key) }
        guard let row = row(key), let col = row.col else { return }
        let line = reactionLine(reactions[key] ?? [:])
        if row.reacts == nil, !line.isEmpty {
            let l = NSTextField(labelWithString: "")
            l.font = .systemFont(ofSize: 11 * uiScale)
            let p = pill(l)
            p.menu = ctx
            col.addArrangedSubview(p)
            row.reacts = l
        }
        row.reacts?.stringValue = line
        row.reacts?.superview?.isHidden = line.isEmpty
        fitFeed()
    }

    /// /dm [username] [message]: with a message, sends it; with only a name, typed messages go to them until /leave.
    /// Returns what to tell the user when it can't.
    func dmCommand(_ arg: String) -> String? {
        let w = arg.split(separator: " ", maxSplits: 1).map(String.init)
        guard let typed = w.first else { return "/dm [username] [message]" }
        let hits = whoIs(typed, among: roster.filter { $0 != me })
        guard hits.count == 1, roster.contains(hits[0]) else { return hits.count > 1 ? whichOne(hits) : "no one online named \(typed)" }
        guard w.count == 1 else { return sendDM(w[1], to: hits[0]) }
        if let k = known[hits[0]], pins[hits[0]] == k {
            if !room.hasPrefix("@") { roomBeforeDM = room }
            setRoom("@" + hits[0])
            return nil
        }
        return "\(hits[0])'s key isn't trusted. /key \(hits[0]), then /trust \(hits[0])"
    }

    /// A DM: sealed for them, with a copy for me; the host passes it on and keeps nothing. The DM's timer goes with it,
    /// sealed in (see dmPayload), so both Macs delete it then. "": just the timer, after /timer.
    func sendDM(_ text: String, to: String) -> String? {
        guard let k = known[to], pins[to] == k else { return "\(to)'s key isn't trusted. /key \(to), then /trust \(to)" }
        var t = dmTimer(to)
        if t.at == 0 { t.at = Date().timeIntervalSince1970; setDMTimer(to, t.ttl, at: t.at) }  // the first DM settles it
        guard let sealed = seal(dmPayload(emojify(text), ttl: t.ttl, at: t.at), room: "@dm", from: me, to: [to: k, me: publicKey(identity)], with: identity)
        else { return "couldn't encrypt that message" }
        if !oldHost() { line?.send(Msg(t: "dm", text: to, ct: sealed.ct, wraps: sealed.wraps)) }
        return nil
    }

    /// The timer this DM shares with `who`, and when either of us set it. Never set: my Settings default, at 0.
    func dmTimer(_ who: String) -> (ttl: Double, at: Double) {
        guard let t = d.dictionary(forKey: "dmTimers")?[who] as? [Double], t.count == 2 else { return (d.double(forKey: "dmTimer"), 0) }
        return (t[0], t[1])
    }

    func setDMTimer(_ who: String, _ ttl: Double, at: Double) {
        var all = d.dictionary(forKey: "dmTimers") ?? [:]
        all[who] = [ttl, at]
        d.set(all, forKey: "dmTimers")
    }

    func gotDM(_ m: Msg) {
        let from = m.from ?? "?", mine = from == me
        guard d.bool(forKey: "receive") || mine, let ct = m.ct, let wrap = m.wraps?[me],
              let key = mine ? publicKey(identity) : known[from], mine || pins[from] == key,
              let sealed = open(ct: ct, wrap: wrap, room: "@dm", from: from, senderKey: key, with: identity), let p = dmParse(sealed)
        else { return }
        let other = mine ? m.text ?? "?" : from
        if p.at > dmTimer(other).at { setDMTimer(other, p.ttl, at: p.at) }  // the newest setting wins on both Macs
        if p.text.isEmpty { return show("\(mine ? "you" : shown(from)) set DMs with \(mine ? shown(other) : "you") to \(timerText(p.ttl))", dim: true) }
        var kept = m
        kept.wraps = [me: wrap]  // still sealed on disk: the copy only this Mac can open
        let s = SavedDM(m: kept, me: me, key: key, until: p.ttl > 0 ? (m.ts ?? Date().timeIntervalSince1970) + p.ttl : 0)
        savedDMs.append(s)
        saveDMs()
        showDM(s, text: p.text)
        if !mine, myStatus != 1, d.bool(forKey: "mentionSound") { NSSound(named: "Glass")?.play() }
    }

    func showDM(_ s: SavedDM, text: String) {
        var m = s.m  // my name then; it may have changed since
        if m.from == s.me { m.from = me } else if m.text == s.me { m.text = me }
        let other = (m.from == me ? m.text : m.from) ?? "?"
        let row = showMessage(m, text: render(text), raw: text, dm: other)
        if m.from != me { lastHeard["@" + other] = (row.key, other, text, "@" + other) }  // for /reply inside the DM
        guard s.until > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, s.until - Date().timeIntervalSince1970)) { [weak self, weak row] in
            if let row { self?.drop(row) }
            self?.saveDMs()  // drops it from disk too
        }
    }

    /// DMs from before, once a launch: from disk, still sealed, minus any whose timer ran out.
    func loadDMs() {
        savedDMs = liveDMs((try? JSONDecoder().decode([SavedDM].self, from: Data(contentsOf: dmFile))) ?? [], at: Date().timeIntervalSince1970)
        for s in savedDMs where !blocked.contains(s.m.from ?? "") {
            if let ct = s.m.ct, let wrap = s.m.wraps?[s.me],
               let sealed = open(ct: ct, wrap: wrap, room: "@dm", from: s.m.from ?? "", senderKey: s.key, with: identity),
               let p = dmParse(sealed) { showDM(s, text: p.text) }
        }
        saveDMs()
    }

    func saveDMs() {
        savedDMs = liveDMs(savedDMs, at: Date().timeIntervalSince1970)
        guard let data = try? JSONEncoder().encode(savedDMs) else { return }
        FileManager.default.createFile(atPath: dmFile.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    /// The online list changed: a note for friends who just came online.
    func friendAlerts(was: Set<String>, now: Set<String>) {
        let t = Date()
        for f in friends where was.contains(f) && !now.contains(f) { friendLeft[f] = t }
        for f in cameOnline(friends, was: was, now: now, left: friendLeft, at: t) { show("★ \(shown(f)) is online", dim: true) }
    }

    /// Messages in rooms I'm not in right now: their total beside the menu bar icon.
    func showUnread() {
        let n = unread.values.reduce(0, +)
        status.length = n > 0 ? NSStatusItem.variableLength : NSStatusItem.squareLength
        status.button?.imagePosition = .imageLeft
        status.button?.title = n > 0 ? "\(n)" : ""
    }

    // MARK: Right-click on a message

    func messageItems(_ menu: NSMenu) {
        var v = feed.contentView?.hitTest(feed.convertPoint(fromScreen: NSEvent.mouseLocation))
        while let x = v, !(x is Row) { v = x.superview }
        ctxRow = v as? Row
        guard let row = ctxRow, let m = row.msg else { return }
        func item(_ title: String, _ action: Selector?, _ obj: Any? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.representedObject = obj
            return i
        }
        menu.addItem(item("Reply", #selector(replyPicked)))
        if m.t == "say" {
            let react = item("React", nil), faces = NSMenu()
            reactEmoji.forEach { faces.addItem(item($0, #selector(reactPicked(_:)), $0)) }
            react.submenu = faces
            menu.addItem(react)
            if polls[row.key] != nil { menu.addItem(item("Show poll", #selector(pollPicked))) }
            if m.from == me, Date().timeIntervalSince1970 - row.ts <= 30 { menu.addItem(item("Undo", #selector(undoPicked))) }
        }
        menu.addItem(.separator())
    }

    @objc func replyPicked() {
        guard let row = ctxRow, let m = row.msg, let from = m.from else { return }
        let r = m.t == "dm" ? "@" + (from == me ? m.text ?? "" : from) : m.room ?? "public"
        if r.hasPrefix("@"), !room.hasPrefix("@") { roomBeforeDM = room }
        replyTo = (row.key, from, row.text, r)
        setRoom(r)
        if !input.isVisible { toggleInput() }
    }

    @objc func reactPicked(_ i: NSMenuItem) {
        guard let row = ctxRow, let e = i.representedObject as? String else { return }
        say(e, in: row.msg?.room ?? "public", kind: "react", re: row.key)
    }

    @objc func pollPicked() {
        if let key = ctxRow?.key { showPoll(key) }
    }

    @objc func undoPicked() {
        guard let row = ctxRow, !oldHost() else { return }
        line?.send(Msg(t: "unsay", room: row.msg?.room, ts: row.ts))
    }
}

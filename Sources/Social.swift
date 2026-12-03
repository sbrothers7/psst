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
/// A DM written while they or I were offline: sealed for me alone (`me`: my name then) until it can go (see sendPending).
struct PendingDM: Codable { var to: String, me: String, ct: String, wrap: String, at: Double }

/// DM timers as /timer and Settings offer them: how it reads, what /timer takes, seconds (0: never).
let dmTimes: [(label: String, word: String, ttl: Double)] = [("1 hour", "1h", 3600), ("1 day", "1d", 86400), ("1 week", "1w", 604800),
                                                             ("4 weeks", "4w", 2_419_200), ("never", "never", 0)]
func timerText(_ ttl: Double) -> String {
    ttl == 0 ? "never disappear" : "disappear after " + (dmTimes.first { $0.ttl == ttl }?.label ?? String(format: "%.0f hours", ttl / 3600))
}

/// What a DM seals: its timer and when that was set, the sender's name color if they picked one, then the text. Each DM
/// has one timer, the newest setting on either Mac, and the host never sees it. No text: the timer changed.
/// Psst 1.3.0 reads the two numbers and skips the color.
func dmPayload(_ text: String, ttl: Double, at: Double, color: String? = nil) -> String {
    "\(ttl) \(at)" + (color.map { " " + $0 } ?? "") + "\n" + text
}
func dmParse(_ s: String) -> (ttl: Double, at: Double, text: String, color: String?)? {
    guard let nl = s.firstIndex(of: "\n") else { return nil }
    let w = s[..<nl].split(separator: " ").map(String.init)
    guard (2...3).contains(w.count), let ttl = Double(w[0]), let at = Double(w[1]), (0...315_360_000).contains(ttl), at.isFinite  // up to 10 years
    else { return nil }
    return (ttl, at, String(s[s.index(after: nl)...]), w.count == 3 ? w[2] : nil)
}

/// Anything in a DM besides a message: its kind, the message it's about, then its text. Reactions, edits, polls and
/// votes as rooms have them (see Msg.kind); "undo" takes one back; "read": they've seen up to it; "typing".
/// Its first line isn't a timer, so Psst 1.3.0, which has none of these in DMs, drops it instead of showing it.
let dmKinds = ["react", "edit", "poll", "vote", "close", "undo", "read", "typing"]
func dmExtra(_ kind: String, re: String = "", text: String = "") -> String { [kind, re, text].joined(separator: "\n") }
func dmExtraParse(_ s: String) -> (kind: String, re: String, text: String)? {
    let p = s.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
    guard p.count == 3, dmKinds.contains(p[0]) else { return nil }
    return (p[0], p[1], p[2])
}

/// The DMs whose timer hasn't run out, newest 1000.
// ponytail: the whole file is rewritten per DM; fine at 1000, an append-only log if that ever grows
func liveDMs(_ s: [SavedDM], at now: Double) -> [SavedDM] { Array(s.filter { $0.until == 0 || $0.until > now }.suffix(1000)) }

let dmPage = 50  // DM messages shown at a time; scrolling up shows more (see olderDMs)
let dmFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Psst/dms.json")

extension App {
    /// Sends to room `r`: plain in public; in a private room sealed for the members whose key I trust; "@ana": a DM.
    func say(_ text: String, in r: String, kind: String? = nil, re: String? = nil) {
        if r.hasPrefix("@") {
            if let problem = sendDM(text, to: String(r.dropFirst()), kind: kind, re: re) { show(problem, dim: true) }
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
            if m.kind == "react" { toggleReaction(re, from: from, text) }
            else if m.kind == "close" { gotClose(re, from: from, at: ts) }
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

    /// /undo in a DM: the sender's own message goes from both Macs, and from disk.
    func undoDM(_ m: Msg, _ re: String) {
        guard let from = m.from, let ts = Double(re.prefix { $0 != " " }), re == "\(ts) \(from)", (m.ts ?? 0) - ts <= 40 else { return }
        gotUnsay(Msg(t: "unsay", room: roomOf(m), from: from, ts: ts))
        savedDMs.removeAll { $0.m.ts == ts && ($0.m.from == $0.me ? me : $0.m.from) == from }
        saveDMs()
    }

    /// Their receipt: a small ✓ beside my message they've seen, on the inner side, moved down from the one before.
    func showRead(_ r: String, _ key: String) {
        if let old = readKey[r] { row(old)?.seen?.removeFromSuperview() }
        readKey[r] = key
        guard let row = row(key), row.msg?.from == me, let bubble = row.col?.arrangedSubviews.first(where: { $0 is Bubble }) else { return }
        let check = NSImageView(image: NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Read") ?? NSImage())
        check.symbolConfiguration = .init(pointSize: 9 * uiScale, weight: .bold)
        check.contentTintColor = .secondaryLabelColor
        check.toolTip = "Read"
        check.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(check)
        NSLayoutConstraint.activate([check.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -4),
            row.right ? check.trailingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: -4) : check.leadingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: 4)])
        row.seen = check
    }

    /// In a DM with the chat bar open: tells them I've seen their latest message, once per message.
    func markRead() {
        guard room.hasPrefix("@"), input.isVisible, let last = lastHeard[room], readSent[room] != last.key,
              sendQuiet(dmExtra("read", re: last.key), to: last.from) else { return }
        readSent[room] = last.key
    }

    func toggleReaction(_ re: String, from: String, _ e: String) {
        reactions[re, default: [:]][from] = reactions[re]?[from] == e ? nil : e  // the same one again takes it back
    }

    func row(_ key: String) -> Row? { stack.arrangedSubviews.lazy.compactMap { $0 as? Row }.first { $0.key == key } }

    /// Brings a message up to date: its reactions, or a poll's window.
    func refresh(_ key: String) {
        if polls[key] != nil { drawPoll(key) }
        guard let row = row(key), let col = row.col else { return }
        let line = reactionLine(reactions[key] ?? [:])
        if row.reacts == nil, !line.isEmpty {
            let l = Plain(labelWithString: "")
            l.font = .systemFont(ofSize: 11 * uiScale)
            let p = pill(l)
            p.menu = ctx
            col.insertArrangedSubview(p, at: row.seen.flatMap { col.arrangedSubviews.firstIndex(of: $0) } ?? col.arrangedSubviews.count)  // above "Read"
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
        var hits = whoIs(typed, among: roster.filter { $0 != me })
        if hits.isEmpty { hits = whoIs(typed, among: pins.keys.filter { $0 != me }) }  // offline, seen before: it waits for them
        guard hits.count == 1 else { return hits.count > 1 ? whichOne(hits) : "no one online named \(typed)" }
        guard w.count == 1 else { return sendDM(w[1], to: hits[0]) }
        if let k = known[hits[0]] ?? pins[hits[0]], pins[hits[0]] == k { go(to: "@" + hits[0]); return nil }
        return "\(hits[0])'s key isn't trusted. /key \(hits[0]), then /trust \(hits[0])"
    }

    /// A DM: sealed for them, with a copy for me; the host passes it on and keeps nothing. The DM's timer goes with it,
    /// sealed in (see dmPayload), so both Macs delete it then. "": just the timer, after /timer. `kind`, `re`: a reaction,
    /// edit, poll, vote or undo, as say has them (see dmExtra).
    /// Offline (them or me): kept on this Mac, sealed with the key I trusted, and sent once they're online.
    func sendDM(_ text: String, to: String, kind: String? = nil, re: String? = nil) -> String? {
        guard let k = known[to] ?? pins[to], pins[to] == k else {  // known: seen online this launch
            return known[to] == nil ? "no key seen for \(to) yet. /dm them once they're online" : "\(to)'s key isn't trusted. /key \(to), then /trust \(to)"
        }
        var t = dmTimer(to)
        if t.at == 0 { t.at = Date().timeIntervalSince1970; setDMTimer(to, t.ttl, at: t.at) }  // the first DM settles it
        let body = kind.map { dmExtra($0, re: re ?? "", text: text) } ?? dmPayload(emojify(text), ttl: t.ttl, at: t.at,
                                                                                         color: d.string(forKey: "color").flatMap { $0 == "auto" ? nil : $0 })
        guard line != nil, hostVersion != nil, roster.contains(to) else { return hold(body, for: to) }
        guard let sealed = seal(body, room: "@dm", from: me, to: [to: k, me: publicKey(identity)], with: identity)
        else { return "couldn't encrypt that message" }
        line?.send(Msg(t: "dm", text: to, ct: sealed.ct, wraps: sealed.wraps))
        return nil
    }

    var pendingDMs: [PendingDM] {
        get { d.data(forKey: "pendingDMs").flatMap { try? JSONDecoder().decode([PendingDM].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "pendingDMs") }
    }

    /// A DM that can't go yet: kept, and shown in the DM as waiting.
    func hold(_ body: String, for to: String) -> String? {
        guard let mine = seal(body, room: "@dm", from: me, to: [me: publicKey(identity)], with: identity), let wrap = mine.wraps[me]
        else { return "couldn't encrypt that message" }
        let p = PendingDM(to: to, me: me, ct: mine.ct, wrap: wrap, at: Date().timeIntervalSince1970)
        pendingDMs.append(p)
        showPending(p)
        return nil
    }

    /// A waiting DM, as mine but without buttons. A reaction, edit or new timer waits unseen.
    func showPending(_ p: PendingDM) {
        guard let body = open(ct: p.ct, wrap: p.wrap, room: "@dm", from: p.me, senderKey: publicKey(identity), with: identity),
              dmExtraParse(body) == nil, let text = dmParse(body)?.text, !text.isEmpty else { return }
        let shown = NSMutableAttributedString(attributedString: render(text))
        shown.append(styled("  ·  sends when \(self.shown(p.to)) is online", dim: true))
        showMessage(Msg(t: "dm", from: me, text: p.to, ts: p.at), text: shown, raw: text, dm: p.to).msg = nil
    }

    /// Waiting DMs go, oldest first, to whoever is online now with a key I trust; their rows give way to the real ones.
    /// ponytail: if they leave just as it goes, the host drops it; keeping each until it comes back would cover that.
    func sendPending() {
        guard let line, hostVersion != nil else { return }
        var left: [PendingDM] = []
        for p in pendingDMs {
            guard roster.contains(p.to), let k = known[p.to], pins[p.to] == k else { left.append(p); continue }
            for case let row as Row in stack.arrangedSubviews where row.room == "@" + p.to && row.msg == nil && row.ts == p.at { drop(row) }
            if let body = open(ct: p.ct, wrap: p.wrap, room: "@dm", from: p.me, senderKey: publicKey(identity), with: identity),
               let s = seal(body, room: "@dm", from: me, to: [p.to: k, me: publicKey(identity)], with: identity) {
                line.send(Msg(t: "dm", text: p.to, ct: s.ct, wraps: s.wraps))
            }
        }
        pendingDMs = left
    }

    /// Typing or a read receipt: sealed like a DM, for them alone. Quietly nothing (false) if it can't go.
    @discardableResult func sendQuiet(_ body: String, to: String) -> Bool {
        guard let line, hostVersion != nil, roster.contains(to), let k = known[to], pins[to] == k,  // offline: the host would say so each time
              let s = seal(body, room: "@dm", from: me, to: [to: k], with: identity) else { return false }
        line.send(Msg(t: "dm", text: to, ct: s.ct, wraps: s.wraps))
        return true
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
              let sealed = open(ct: ct, wrap: wrap, room: "@dm", from: from, senderKey: key, with: identity)
        else { return }
        let other = mine ? m.text ?? "?" : from, x = dmExtraParse(sealed)
        if x?.kind == "typing" { return mine ? () : gotTyping(Msg(t: "typing", room: "@" + from, from: from, text: x?.text)) }
        if x?.kind == "read", mine || readKey["@" + from] == x?.re { return }  // already showing
        var ttl = dmTimer(other).ttl  // a reaction goes when the DM's timer says
        if x == nil {
            guard let p = dmParse(sealed) else { return }
            if p.at > dmTimer(other).at { setDMTimer(other, p.ttl, at: p.at) }  // the newest setting wins on both Macs
            if !mine, let c = p.color { noteColor(from, c) }  // none: auto, or Psst 1.3.0, which never says
            if p.text.isEmpty { return show("\(mine ? "you" : shown(from)) set DMs with \(mine ? shown(other) : "you") to \(timerText(p.ttl))", dim: true) }
            ttl = p.ttl
        }
        if !mine, typers.removeValue(forKey: "@\(from) \(from)") != nil { showTyping() }
        if x == nil, !mine, room != "@" + from { unread["@" + from, default: 0] += 1 }
        var kept = m
        kept.wraps = [me: wrap]  // still sealed on disk: the copy only this Mac can open
        let s = SavedDM(m: kept, me: me, key: key, until: ttl > 0 ? (m.ts ?? Date().timeIntervalSince1970) + ttl : 0)
        if x?.kind != "undo" { savedDMs.append(s); saveDMs() }  // an undo takes its message off disk instead
        showDM(s, sealed)
        if x == nil, !mine, myStatus != 1, d.bool(forKey: "mentionSound") { NSSound(named: "Glass")?.play() }
        markRead()
    }

    /// A DM as opened: a message into the feed, or what goes on one (see dmExtra).
    func showDM(_ s: SavedDM, _ sealed: String) {
        var m = s.m  // my name then; it may have changed since
        if m.from == s.me { m.from = me } else if m.text == s.me { m.text = me }
        let other = (m.from == me ? m.text : m.from) ?? "?", r = "@" + other
        if let x = dmExtraParse(sealed) {
            switch x.kind {
            case "read": if m.from != me { showRead(r, x.re) }
            case "undo": undoDM(m, x.re)
            default:  // reactions, edits, polls and votes: as in a room
                (m.room, m.kind, m.re) = (r, x.kind, x.re)
                gotSay(m, x.text)
            }
            return
        }
        guard let p = dmParse(sealed) else { return }
        let text = p.text
        m.color = p.color
        let row = showMessage(m, text: render(text), raw: text, dm: other)
        if m.from != me { lastHeard[r] = (row.key, other, text, r) } else { myLast[r] = m.ts }  // for /reply, /react, /undo, ↑
        guard s.until > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, s.until - Date().timeIntervalSince1970)) { [weak self, weak row] in
            if let row { self?.drop(row) }
            self?.saveDMs()  // drops it from disk too
        }
    }

    /// DMs from before, once a launch: from disk, still sealed, minus any whose timer ran out. The newest page of each;
    /// scrolling to the top of one shows the page before (see olderDMs).
    func loadDMs() {
        savedDMs = liveDMs((try? JSONDecoder().decode([SavedDM].self, from: Data(contentsOf: dmFile))) ?? [], at: Date().timeIntervalSince1970)
        for who in Set(savedDMs.map(dmWith)) { showDMPage(who, before: .infinity) }
        pendingDMs.forEach(showPending)
        saveDMs()
    }

    /// The color `name` picked, from their latest room message or DM that says; mine from Settings. Kept, so DMs from
    /// before and from Psst 1.3.0 (whose DMs don't say) show in it too. nil: none, their name picks one (see nameColor).
    func colorOf(_ name: String) -> String? { name == me ? d.string(forKey: "color") : colors[name] }

    func noteColor(_ name: String, _ pick: String?) {
        guard name != me, colors[name] != pick else { return }
        colors[name] = pick
        d.set(colors, forKey: "colors")
    }

    /// The other one in a saved DM.
    func dmWith(_ s: SavedDM) -> String { (s.m.from == s.me ? s.m.text : s.m.from) ?? "?" }

    /// The `dmPage` messages with `who` just before `before`, with the reactions, edits and the rest from among them.
    func showDMPage(_ who: String, before: Double) {
        guard !blocked.contains(who) else { return }
        let opened = savedDMs.filter { dmWith($0) == who && ($0.m.ts ?? 0) < before }.sorted { ($0.m.ts ?? 0) < ($1.m.ts ?? 0) }.compactMap { s in
            s.m.ct.flatMap { ct in s.m.wraps?[s.me].flatMap { open(ct: ct, wrap: $0, room: "@dm", from: s.m.from ?? "", senderKey: s.key, with: identity) } }.map { (s, $0) }
        }
        let messages = opened.filter { dmExtraParse($0.1) == nil }
        let from = messages.count > dmPage ? messages[messages.count - dmPage].0.m.ts ?? 0 : -Double.infinity
        for (s, sealed) in opened where (s.m.ts ?? 0) >= from { showDM(s, sealed) }
    }

    /// Scrolled to the top of a DM with the chat bar open: the page before, if there is one, above what's there,
    /// staying on the message that was at the top.
    func olderDMs() {
        guard input.isVisible, room.hasPrefix("@"), !loadingOlder else { return }
        let who = String(room.dropFirst())
        let top = stack.arrangedSubviews.lazy.compactMap { $0 as? Row }.first { $0.room == self.room && $0.msg != nil }?.ts ?? .infinity
        guard olderTried != "\(room) \(top)", savedDMs.contains(where: { dmWith($0) == who && ($0.m.ts ?? 0) < top }) else { return }
        olderTried = "\(room) \(top)"  // scrolling on at the top asks again only once more came in
        let had = Set(stack.arrangedSubviews.map(ObjectIdentifier.init)), height = feedDoc.frame.height, y = feedDoc.visibleRect.minY
        loadingOlder = true  // each comes in hidden, without fitting the feed: then all at once (see addRow)
        showDMPage(who, before: top)
        loadingOlder = false
        let new = stack.arrangedSubviews.compactMap { $0 as? Row }.filter { !had.contains(ObjectIdentifier($0)) }
        new.forEach { $0.isHidden = !here($0) }
        fitFeed()
        for row in new where reactions[row.key] != nil { refresh(row.key) }  // ones that came later, while it wasn't shown
        feedDoc.scroll(NSPoint(x: 0, y: y + feedDoc.frame.height - height))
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

    /// Messages in rooms and DMs I'm not in right now, beside the menu bar icon: the rooms' total, then the DMs' in a
    /// red dot.
    func showUnread() {
        let dms = unread.filter { $0.key.hasPrefix("@") }.values.reduce(0, +), rooms = unread.values.reduce(0, +) - dms
        let t = NSMutableAttributedString(), font = NSFont.menuBarFont(ofSize: 0)
        if rooms > 0 { t.append(NSAttributedString(string: "\(rooms)", attributes: [.font: font, .foregroundColor: NSColor.labelColor])) }
        if dms > 0 {
            let a = NSTextAttachment(), img = badge(dms)
            a.image = img
            a.bounds = NSRect(x: 0, y: (font.capHeight - img.size.height) / 2, width: img.size.width, height: img.size.height)  // centered on the digits
            if rooms > 0 { t.append(NSAttributedString(string: " ", attributes: [.font: font])) }
            t.append(NSAttributedString(attachment: a))
        }
        gripBadge.image = dms > 0 ? badge(dms, height: 12 * uiScale) : nil
        gripBadge.isHidden = dms == 0
        (grip.superview as? NSStackView)?.setCustomSpacing(max(6, (gripBadge.image?.size.width ?? 0) - 3), after: grip)  // the typing clears it
        status.length = t.length > 0 ? NSStatusItem.variableLength : NSStatusItem.squareLength
        status.button?.imagePosition = .imageLeft
        status.button?.attributedTitle = t
    }

    // MARK: Buttons on a message

    /// Beside the message under the mouse, its buttons: edit (mine), reply, react, its poll, undo (mine, for 30 s); with
    /// Shift held, copy and delete instead. The one under the mouse lit. Every mouse move, scroll and Shift (see
    /// updateClickThrough). With the chat bar closed, only if the messages aren't locked.
    func updateHover() {
        let p = NSEvent.mouseLocation
        var v = feed.isVisible && feed.alphaValue > 0 && feed.frame.contains(p) && (input.isVisible || !d.bool(forKey: "locked"))
            ? feed.contentView?.hitTest(feed.convertPoint(fromScreen: p)) : nil
        while let x = v, !(x is Row) { v = x.superview }
        let row = (v as? Row).flatMap { $0.msg == nil || $0.isHidden ? nil : $0 }, shift = NSEvent.modifierFlags.contains(.shift)
        if row !== hoverRow || shift != hoverShift {
            hoverBar?.removeFromSuperview()
            (hoverRow, hoverShift) = (row, shift)
            if let row { messageButtons(row) }
        }
        for case let b as IconButton in hoverBar?.subviews ?? [] {
            let on = b.window.map { b.bounds.contains(b.convert($0.convertPoint(fromScreen: p), from: nil)) } ?? false
            if b.lit != on { b.lit = on }
        }
    }

    /// The buttons, beside the bubble on the inner side, where its narrower wrap leaves room. `emoji`: React picked, so
    /// the faces to pick from instead.
    func messageButtons(_ row: Row, emoji: Bool = false) {
        hoverBar?.removeFromSuperview()
        guard let m = row.msg, let bubble = row.col?.arrangedSubviews.first(where: { $0 is Bubble }) else { return }
        func button(_ symbol: String, _ tip: String, _ action: Selector) -> IconButton {
            let b = IconButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: self, action: action)
            b.symbolConfiguration = .init(pointSize: 12 * uiScale, weight: .medium)
            b.toolTip = tip
            return b
        }
        let talk = m.t == "say" || m.t == "dm", mine = m.from == me
        var views: [IconButton] = []
        if emoji { views = reactEmoji.map { IconButton(title: $0, target: self, action: #selector(reactPicked(_:))) } }
        else if hoverShift {  // in place of the usual ones: all of them and these don't fit beside a wide bubble
            views = [button("doc.on.doc", "Copy text", #selector(copyPicked)), button("trash", "Delete for me", #selector(deletePicked))]
        } else {
            if talk, mine, m.kind == nil { views.append(button("pencil", "Edit", #selector(editPicked))) }
            views.append(button("arrowshape.turn.up.left", "Reply", #selector(replyPicked)))
            if talk { views.append(button("face.smiling", "React", #selector(reactOpen))) }
            if polls[row.key] != nil { views.append(button("chart.bar", "Show poll", #selector(pollPicked))) }
            if talk, mine, Date().timeIntervalSince1970 - row.ts <= 30 { views.append(button("arrow.uturn.backward", "Undo", #selector(undoPicked))) }
        }
        views.forEach { ($0.isBordered, $0.font, $0.lit) = (false, .systemFont(ofSize: 13 * uiScale), false) }
        if emoji { views.forEach { $0.widthAnchor.constraint(equalToConstant: 18 * uiScale).isActive = true } }  // all 5 fit beside a full-width bubble
        let line = NSStackView(views: views)
        line.spacing = (emoji ? 3 : 8) * uiScale
        line.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(line)
        let edge = row.seen ?? bubble  // past the ✓, if it has one
        NSLayoutConstraint.activate([line.centerYAnchor.constraint(equalTo: bubble.centerYAnchor), line.heightAnchor.constraint(equalToConstant: 18 * uiScale),
            row.right ? line.trailingAnchor.constraint(equalTo: edge.leadingAnchor, constant: -8) : line.leadingAnchor.constraint(equalTo: edge.trailingAnchor, constant: 8)])
        hoverBar = line
    }

    @objc func reactOpen() {
        if let row = hoverRow { messageButtons(row, emoji: true) }
    }

    /// Where a message was: its room, or "@name" for a DM with name.
    func roomOf(_ m: Msg) -> String { m.t == "dm" ? "@" + ((m.from == me ? m.text : m.from) ?? "") : m.room ?? "public" }

    @objc func replyPicked() {
        guard let row = hoverRow, let m = row.msg, let from = m.from else { return }
        let r = roomOf(m)
        replyTo = (row.key, from, row.text, r)
        go(to: r)
        if !input.isVisible { toggleInput() }
    }

    @objc func reactPicked(_ b: NSButton) {
        guard let row = hoverRow else { return }
        say(b.title, in: row.msg.map(roomOf) ?? "public", kind: "react", re: row.key)
        messageButtons(row)
    }

    @objc func pollPicked() {
        if let key = hoverRow?.key { showPoll(key) }
    }

    @objc func undoPicked() {
        guard let row = hoverRow, let m = row.msg else { return }
        if m.t == "dm" { return say("", in: roomOf(m), kind: "undo", re: row.key) }
        if !oldHost() { line?.send(Msg(t: "unsay", room: m.room, ts: row.ts)) }
    }

    /// My message's text into the chat bar, to change it (as ↑ does for the latest).
    @objc func editPicked() {
        guard let row = hoverRow, let m = row.msg else { return }
        go(to: roomOf(m))  // first: a new room stops any editing
        if !input.isVisible { toggleInput() }
        startEdit(row)
    }

    @objc func copyPicked() {
        guard let row = hoverRow else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.text, forType: .string)
    }

    /// Gone from this Mac only. A DM from disk; a room's message stays gone when history comes again (see deleted),
    /// for the longest a host keeps it.
    @objc func deletePicked() {
        guard let row = hoverRow, let m = row.msg, let from = m.from else { return }
        if m.t == "dm" {
            savedDMs.removeAll { $0.m.ts == row.ts && ($0.m.from == $0.me ? me : $0.m.from) == from }
            saveDMs()
        } else {
            let now = Date().timeIntervalSince1970
            d.set((d.dictionary(forKey: "deleted") as? [String: Double] ?? [:]).filter { $0.value > now - 86400 }.merging([row.key: now]) { $1 }, forKey: "deleted")
        }
        gotUnsay(Msg(t: "unsay", room: roomOf(m), from: from, ts: row.ts))
    }

    /// Whether I deleted the room message with this key (see deletePicked).
    func deleted(_ key: String) -> Bool { d.dictionary(forKey: "deleted")?[key] != nil }
}

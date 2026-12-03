import AppKit

// MARK: - Typing indicator
//
// While someone types a message, the rest of that room sees "ana is typing…" at the bottom of the feed, until they
// send or stop for 5 s. The "typing" setting turns both directions off: nothing sent, nothing shown.
// In public it's only for small groups: with more than 5 people online it would always be on. In a DM it goes sealed,
// as a DM (see sendQuiet).

/// Whether typing shows in `room` with `online` people connected: always in private rooms, in public up to 5.
func typingShown(in room: String, online: Int) -> Bool { room != "public" || online <= 5 }

extension App {
    /// Tells the room I'm typing in, at most every 3 s. Not for commands, and not in public while invisible. Turning what's
    /// typed into a command, or clearing it, calls it off at once ("stop") instead of leaving it up for its 5 s.
    // ponytail: an older host or Psst reads "stop" as one more "typing"; it then stays its 5 s, as before
    func sendTyping() {
        let t = field.stringValue
        guard let line else { return }
        if t.isEmpty || t.hasPrefix("/") {
            guard Date().timeIntervalSince(typingSentAt) < 5 else { return }
            typingSentAt = .distantPast
            if typingTo.hasPrefix("@") { sendQuiet(dmExtra("typing", text: "stop"), to: String(typingTo.dropFirst())) }
            else { line.send(Msg(t: "typing", room: typingTo, text: "stop")) }
            return
        }
        guard d.bool(forKey: "typing"), Date().timeIntervalSince(typingSentAt) > 3 else { return }
        let to = t.hasPrefix("#") && t.contains(" ") ? clean(String(t.dropFirst().prefix { $0 != " " }), lower: true) : room
        guard to != "public" || myStatus != 2, typingShown(in: to, online: roster.count) else { return }
        (typingSentAt, typingTo) = (Date(), to)
        if to.hasPrefix("@") { sendQuiet(dmExtra("typing"), to: String(to.dropFirst())); return }  // the host can't tell it from a DM
        line.send(Msg(t: "typing", room: to))
    }

    func gotTyping(_ m: Msg) {
        guard d.bool(forKey: "typing"), d.bool(forKey: "receive"), let from = m.from, from != me, !blocked.contains(from) else { return }
        let r = m.room ?? "public"
        if m.text == "stop" { if typers.removeValue(forKey: "\(r) \(from)") != nil { showTyping() }; return }  // a command now
        guard typingShown(in: r, online: roster.count) else { return }  // an older Psst still sends it
        let place = r == "public" ? "" : !r.hasPrefix("@") ? " in #\(r)" : r == room ? "" : " in a DM"
        typers["\(r) \(from)"] = ((friendNames[from] ?? m.nick ?? from) + place, Date() + 5)
        showTyping()
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in self?.showTyping() }
    }

    /// Redraws the indicator, dropping anyone who stopped typing.
    func showTyping() {
        typers = typers.filter { $0.value.until > Date() }
        let who = typers.values.map(\.label).sorted()
        guard !who.isEmpty else {
            if let row = typingRow { drop(row) }
            return typingRow = nil
        }
        let text = styled(who.joined(separator: ", ") + (who.count == 1 ? " is typing…" : " are typing…"), dim: true)
        if let label = (typingRow?.subviews.first as? Bubble)?.subviews.lazy.compactMap({ $0 as? NSTextField }).first {
            label.attributedStringValue = text  // the same row: adding and dropping one costs more the longer the chat
            return fitFeed()
        }
        typingRow = addRow(bubble(text), right: false, ts: .greatestFiniteMagnitude, keep: true)
    }
}

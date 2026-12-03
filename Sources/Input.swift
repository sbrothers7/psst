import AppKit

extension App {
    // MARK: Input + typing guide

    @objc func toggleInput() {
        if name == nil { return showSettings(welcome: true) }
        if input.isVisible { return hideInput() }
        feed.showHere()
        input.showHere()
        input.makeKey()
        input.makeFirstResponder(field)
        showBackdrop(true)
        showFeed(true)
        updateHints()
        markRead()
    }

    func hideInput() {  // an open menu stays for next time: Esc or a pick closes it
        closeSwitcher()
        input.orderOut(nil)
        hints.orderOut(nil)
        showBackdrop(false)
        showFeed(false)
    }

    /// Clicking away closes the chat bar, but not into Settings (or its color picker) and back: changes show as they're made.
    func windowDidResignKey(_ n: Notification) {
        let w = n.object as? NSWindow
        if w === settings { stopRecording() }  // clicked away mid-recording: the old shortcut comes back
        guard w === input || w === settings, input.isVisible else { return }
        DispatchQueue.main.async { [weak self] in  // by then the new key window is known
            guard let self, self.input.isVisible else { return }
            let k = NSApp.keyWindow
            if k !== self.input, k !== self.settings, !(k is NSColorPanel) { self.hideInput() }
        }
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? { (client as? NSTextField) === field ? pairing : nil }

    func controlTextDidChange(_ n: Notification) {
        cmdPos = nil  // typed over a recalled command: arrows move through the guide again
        let long = expand(field.stringValue)  // "/r c " becomes "/room create ", so the guide and quoting see the long form
        if long != field.stringValue {
            field.stringValue = long
            field.currentEditor()?.selectedRange = NSRange(location: (long as NSString).length, length: 0)
        }
        if menu != nil, field.stringValue.hasPrefix("/") { menu = nil }  // a new command gets its own guide, not an old menu behind it
        if let q = quoteDesc(field.stringValue) {
            field.stringValue = q.text
            field.currentEditor()?.selectedRange = NSRange(location: q.cursor, length: 0)
        }
        pick = 0
        if !field.stringValue.isEmpty { closeSwitcher() }  // typing: back to the chat
        updateHints()
        sendTyping()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if let done = switcherKey(sel) { return done }  // the rooms and DMs panel is open
        let open = !suggestions.isEmpty, row = open ? suggestions[pick] : nil, text = field.stringValue
        let up = sel == #selector(NSResponder.moveUp(_:)), editable = up && text.isEmpty && !open ? lastEditable() : nil
        switch sel {
        case _ where up && (cmdPos != nil || text == "/" && !sentCommands.isEmpty): browseCommands(-1)
        case #selector(NSResponder.moveDown(_:)) where cmdPos != nil: browseCommands(1)
        case _ where editable != nil: startEdit(editable!)
        case #selector(NSResponder.moveUp(_:)) where open:
            pick = (pick + suggestions.count - 1) % suggestions.count
            updateHints()
        case #selector(NSResponder.moveDown(_:)) where open:
            pick = (pick + 1) % suggestions.count
            updateHints()
        case #selector(NSResponder.insertTab(_:)) where open:
            if row!.sub != nil { pickInto(row!) } else { accept() }
        case #selector(NSResponder.deleteBackward(_:)) where textView.selectedRange().length == 0 && emptyPair(text, at: textView.selectedRange().location):
            let both = NSRange(location: textView.selectedRange().location - 1, length: 2)
            if textView.shouldChangeText(in: both, replacementString: "") { textView.replaceCharacters(in: both, with: ""); textView.didChangeText() }
        case #selector(NSResponder.insertNewline(_:)) where NSApp.currentEvent?.modifierFlags.contains(.shift) == true:
            textView.insertNewlineIgnoringFieldEditor(nil)  // Shift+Enter: a new line in the message
        case #selector(NSResponder.insertNewline(_:)):
            if let row, row.sub != nil { pickInto(row); break }  // a person or room: what to do with them
            if let row, !row.run, row.replace != text { accept(); break }  // emoji, #room, a password still to type
            field.stringValue = ""  // commands go like messages: sent, and the field is empty again
            cmdPos = nil
            let was = menu
            if editing != nil { sendEdit(text) } else { submit(row?.run == true ? row!.replace.trimmingCharacters(in: .whitespaces) : text) }
            if let was, menu?.source == was.source, menu?.path == was.path { menu = nil }  // picked and done; a list it opened stays
            updateHints()
        case #selector(NSResponder.cancelOperation(_:)):
            if !text.isEmpty, open { suggestions = []; hints.orderOut(nil) }  // typing: put the guide away
            else if editing != nil { editing = nil; field.stringValue = ""; updateHints() }  // not editing after all
            else if menu != nil, text.isEmpty {  // a level at a time (a pick closes the whole menu)
                if menu!.path.isEmpty { menu = nil } else {
                    let back = menu!.path.removeLast()  // highlight who we came from, wherever they are in the list now
                    pick = menuRows(menu!.source, menu!.path, guide).rows.firstIndex { $0.label == back } ?? 0
                }
                updateHints()
            } else if replyTo != nil, text.isEmpty { replyTo = nil; setRoom(room) }  // not replying after all
            else { hideInput() }
        default:
            return false
        }
        return true
    }

    /// ↑ with nothing typed: my latest message in this room, if it's a plain one still in the feed.
    func lastEditable() -> Row? {
        guard let ts = myLast[room], let r = row("\(ts) \(me)"), ["say", "dm"].contains(r.msg?.t ?? ""), r.msg?.kind == nil else { return nil }
        return r
    }

    func startEdit(_ r: Row) {
        editing = r.key
        field.stringValue = r.text
        field.currentEditor()?.selectedRange = NSRange(location: (r.text as NSString).length, length: 0)
        updateHints()
    }

    /// Enter while editing: the new text replaces my message on every screen. Unchanged or emptied: nothing happens.
    func sendEdit(_ raw: String) {
        guard let key = editing else { return }
        editing = nil
        let text = emojify(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let r = row(key), !text.isEmpty, text != r.text else { return }
        say(text, in: r.msg.map(roomOf) ?? room, kind: "edit", re: key)
    }

    /// ↑ after / (and ↑ ↓ from there): the commands sent this session, newest first; past the newest, back to /.
    func browseCommands(_ step: Int) {
        let i = (cmdPos ?? sentCommands.count) + step
        cmdPos = i >= sentCommands.count ? nil : max(i, 0)
        field.stringValue = cmdPos.map { sentCommands[$0] } ?? "/"
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        pick = 0
        updateHints()
    }

    /// Opens a command's list as a menu (see listMenu).
    func openList(_ source: String) {
        (menu, pick) = ((source, []), 0)
        updateHints()
    }

    /// Opens the picked row's menu: in a menu, one level down; while typing, the list it came from with this row open.
    func pickInto(_ row: Suggestion) {
        if menu != nil, field.stringValue.isEmpty { menu!.path.append(row.label) }
        else { (menu, field.stringValue) = ((row.replace, [row.label]), "") }
        pick = 0
        updateHints()
    }

    func accept() {
        field.stringValue = suggestions[pick].replace
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        pick = 0
        updateHints()
    }

    var guide: Ctx {
        Ctx(me: me, room: room, roster: roster, friends: friends, blocked: blocked, changed: changed.keys.sorted(),
            joined: ["public"] + rooms.subtracting(["public"]).sorted(), invited: invited.sorted(), open: openRooms,
            members: room == "public" ? roster : (members[room] ?? [:]).keys.sorted(), nicks: nicks[room] ?? [:],
            requests: requests[room] ?? [], locked: locked.sorted(), descs: roomDescs, types: roomTypes, asks: asks,
            owner: roomOwner[room] ?? "", bans: roomBans[room] ?? [], status: myStatus, busy: busy, aliases: friendNames, unread: unread,
            polls: polls.values.filter { $0.room == room }.sorted { $0.ts > $1.ts }.map(\.name).reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
    }

    func updateHints() {
        fitInput()
        let typed = field.stringValue, inMenu = menu != nil && typed.isEmpty  // typing shows the guide; the menu waits
        var title: Suggestion?
        if inMenu {
            let r = menuRows(menu!.source, menu!.path, guide)
            menu!.path = Array(menu!.path.prefix(r.depth))  // a picked row that's gone: back up
            (suggestions, title) = (r.rows, r.title)
        } else { suggestions = suggest(typed, guide) }
        let format = inMenu ? nil : paramGuide(typed, guide)
        guard input.isVisible, inMenu || !suggestions.isEmpty || format != nil || editing != nil else { return hints.orderOut(nil) }
        pick = min(pick, max(suggestions.count - 1, 0))
        let s = NSMutableAttributedString()
        // Columns: ▸ marker | label (+ dot) | detail. Wrapped lines stay under their column instead of the left edge.
        let bold = NSFont.systemFont(ofSize: 12 * uiScale, weight: .semibold), indent: CGFloat = 14 * uiScale
        let widest = suggestions.filter { !$0.detail.isEmpty }.map { ($0.label + ($0.dot == nil ? "" : " ●") as NSString).size(withAttributes: [.font: bold]).width }.max() ?? 0
        let col = indent + min(widest, 190 * uiScale) + 16
        let rows = NSMutableParagraphStyle(), head = NSMutableParagraphStyle()
        rows.tabStops = [NSTextTab(textAlignment: .left, location: indent), NSTextTab(textAlignment: .left, location: col)]
        rows.headIndent = col
        head.firstLineHeadIndent = indent
        head.headIndent = indent
        head.paragraphSpacing = 2
        if inMenu {  // the list's command, or the picked person or room; then the way out
            let line = NSMutableAttributedString(attributedString: styled(title?.label ?? menu!.source.trimmingCharacters(in: .whitespaces), bold: true))
            if let on = title?.dot { line.append(styled(on ? " ●" : " ○", color: !on ? .tertiaryLabelColor : title!.busy ? .systemRed : .systemGreen)) }
            line.append(styled(title == nil ? "   esc to close" : "   esc to go back", dim: true))
            line.addAttribute(.paragraphStyle, value: head, range: NSRange(location: 0, length: line.length))
            s.append(line)
        } else if let format {  // command format, the parameter being typed in accent color
            let line = NSMutableAttributedString(attributedString: styled(format.label, dim: true))
            if let r = format.label.range(of: format.focus) {
                line.addAttributes([.foregroundColor: NSColor.controlAccentColor, .font: bold], range: NSRange(r, in: format.label))
            }
            var at = format.label.startIndex  // red star: a required parameter
            while let r = format.label.range(of: "]*", range: at..<format.label.endIndex) {
                line.addAttributes([.foregroundColor: NSColor.systemRed, .font: bold], range: NSRange(format.label.index(before: r.upperBound)..<r.upperBound, in: format.label))
                at = r.upperBound
            }
            line.append(styled("   " + format.help, dim: true))
            line.addAttribute(.paragraphStyle, value: head, range: NSRange(location: 0, length: line.length))
            s.append(line)
        } else if editing != nil {
            let line = NSMutableAttributedString(attributedString: styled("editing your message", bold: true))
            line.append(styled("   enter to save · esc to cancel", dim: true))
            line.addAttribute(.paragraphStyle, value: head, range: NSRange(location: 0, length: line.length))
            s.append(line)
        }
        let body = NSMutableAttributedString()
        var picked = NSRange(location: 0, length: 0)
        for (i, g) in suggestions.enumerated() {
            if body.length > 0 { body.append(styled("\n")) }
            if i == pick { picked.location = body.length }
            body.append(styled((i == pick ? "▸" : "") + "\t" + g.label, dim: i != pick, bold: i == pick))
            if let on = g.dot { body.append(styled(on ? " ●" : " ○", color: !on ? .tertiaryLabelColor : g.busy ? .systemRed : .systemGreen)) }  // red: do not disturb
            if !g.detail.isEmpty { body.append(styled("\t" + g.detail, dim: true)) }
            if i == pick, !inMenu, g.sub == nil, g.replace != typed { body.append(styled("  ⇥ tab", color: .tertiaryLabelColor)) }  // Tab completes
            if i == pick { picked.length = body.length - picked.location }
        }
        if inMenu, suggestions.isEmpty { body.append(styled("\tno one here", dim: true)) }
        body.addAttribute(.paragraphStyle, value: rows, range: NSRange(location: 0, length: body.length))
        // The header stays put; the rows scroll under it, 10 lines tall at most (wheel or trackpad; arrows follow the pick)
        let w = barWidth - 20, layout = hintList.layoutManager!, box = hintList.textContainer!
        hintLabel.attributedStringValue = s
        let top = s.length == 0 ? 0 : ceil(hintLabel.intrinsicContentSize.height)
        let scrollAt = hintScroll.contentView.bounds.origin
        hintList.textStorage?.setAttributedString(body)
        hintList.setFrameSize(NSSize(width: w, height: hintList.frame.height))
        box.containerSize = NSSize(width: w, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: box)
        let full = body.length == 0 ? 0 : ceil(layout.usedRect(for: box).height)
        let list = min(full, ceil(layout.defaultLineHeight(for: .systemFont(ofSize: 12 * uiScale)) * 10))
        let gap: CGFloat = top > 0 && list > 0 ? 2 : 0
        hintLabel.frame = NSRect(x: 0, y: 0, width: w, height: top)
        hintScroll.frame = NSRect(x: 0, y: top + gap, width: w, height: list)
        hintList.frame = NSRect(x: 0, y: 0, width: w, height: full)
        hints.setFrame(NSRect(x: input.frame.minX, y: input.frame.maxY + 4, width: barWidth, height: top + gap + list + 10), display: true)
        placeBackdrop()
        let drawn = "\(typed)\n\(menu.map { $0.source + $0.path.joined() } ?? "")\n\(pick)"
        if drawn != hintsDrawn { hintList.scrollRangeToVisible(picked) } else {  // an update alone keeps where it was scrolled
            hintScroll.contentView.scroll(to: NSPoint(x: 0, y: min(scrollAt.y, max(0, full - list))))
            hintScroll.reflectScrolledClipView(hintScroll.contentView)
        }
        hintsDrawn = drawn
        hints.showHere()
    }

    func setRoom(_ r: String) {
        if r != room, editing != nil { editing = nil; field.stringValue = "" }  // the message being edited is in the old room
        let moved = r != room
        room = r
        if moved, input.isVisible { showFeed(true) }  // its own messages, coming in
        unread[r] = nil
        if replyTo?.room != r { replyTo = nil }
        field.placeholderString = replyTo.map { "replying to " + quoteLine(shown($0.from), $0.text).dropFirst(2) + " · Esc: don't" }
            ?? (r.hasPrefix("@") ? "DM · \(shown(String(r.dropFirst())))" : "#\(r)") + " · / commands · : emoji · **markdown**"
        showState()
        markRead()
    }

    /// Into room or DM `r`, remembering the room a DM was opened from, for /leave.
    func go(to r: String) {
        if r.hasPrefix("@"), !room.hasPrefix("@") { roomBeforeDM = room }
        setRoom(r)
    }

    func submit(_ raw: String) {
        let typed = raw.trimmingCharacters(in: .whitespaces), s = shortForms[typed.lowercased()] ?? expand(typed)
        guard !s.isEmpty else { return }
        let parts = s.split(separator: " ", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        func note(_ text: String) { show(text, dim: true) }
        if s.hasPrefix("/"), s != "/", !(parts[0] == "/join" && arg.contains(" ")), !s.contains(" set password ") {  // for ↑ after /; never a password
            sentCommands = Array((sentCommands.filter { $0 != s } + [s]).suffix(30))
        }
        if let m = menu, asks[m.source]?.contains(where: { $0.replace == s }) == true { (asks[m.source], menu) = (nil, nil) }  // answered
        if let list = listMenu(s), !suggest(list, guide).isEmpty { return openList(list) }  // empty: say so in words below
        if s.hasPrefix("#") {  // "#room message": switch to that room and send there
            let r = clean(String(parts[0].dropFirst()), lower: true)
            if r == "public" || rooms.contains(r) {
                setRoom(r)
                return arg.isEmpty ? note("now in #\(r)") : submit(arg)
            }
            if openRooms[r] != nil { return note("you're not in #\(r). /request \(r) to ask to join") }
        }
        switch parts[0] {  // these work without a host
        case "/quit": return NSApp.terminate(nil)
        case "/settings": return showSettings(welcome: false)
        case "/clear":  // this room, on this Mac only; what's gone stays gone when history comes again (see cleared)
            guard !room.hasPrefix("@") else { return note("/clear only works in rooms") }
            let gone = stack.arrangedSubviews.compactMap { $0 as? Row }.filter { $0.room == room }
            var all = d.dictionary(forKey: "cleared") as? [String: Double] ?? [:]
            all[room] = max(all[room] ?? 0, gone.compactMap { $0.msg?.ts }.max() ?? 0)
            d.set(all, forKey: "cleared")
            gone.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
            return fitFeed()
        case "/version":
            let u = updateText(latest, state: updateState).text
            return note(u.hasPrefix("Psst") ? u : "Psst \(appVersion) · " + u.lowercased())
        case "/uptime":
            guard !me.isEmpty, viaSince > 0 else { return note("not connected to a host") }
            let f = DateComponentsFormatter()
            f.allowedUnits = [.day, .hour, .minute]
            f.unitsStyle = .abbreviated
            f.maximumUnitCount = 2
            let up = f.string(from: max(60, Date().timeIntervalSince1970 - viaSince)) ?? "?"
            if viaID == server?.id { return note("this Mac is the host, up " + up) }
            return note(["the host has been up " + up, hostTrust()].filter { !$0.isEmpty }.joined(separator: ". "))
        case "/help":
            if arg.isEmpty { return showHelp() }
            guard let name = commandName(arg) else { return note("no command /\(arg.drop { $0 == "/" }). /help lists them all") }
            return showHelp(name)
        case "/friend": return note(friend(arg))
        case "/messages":
            guard let on = arg.isEmpty ? !d.bool(forKey: "receive") : onOff(arg) else { return note("/messages on (1) or off (0)") }
            return setReceive(on)
        case "/block":
            let hits = whoIs(arg, among: roster.filter { $0 != me } + blocked)
            guard hits.count == 1 else { return note(whichOne(hits)) }
            let who = hits[0]
            if who.isEmpty { return note(blocked.isEmpty ? "no one blocked" : "blocked: " + blocked.joined(separator: ", ")) }
            if blocked.contains(who) { blocked.removeAll { $0 == who }; return note("unblocked \(who)") }
            blocked.append(who)
            return note("blocked \(who): you won't see their messages or invites")
        case "/key":
            let hits = whoIs(arg, among: Array(known.keys))
            guard hits.count == 1 else { return note(whichOne(hits)) }
            let who = hits[0]
            if who.isEmpty { return note("your key: \(fingerprint(publicKey(identity))). Compare in person with /key \(me.isEmpty ? name ?? "you" : me) on their Mac.") }
            guard let k = known[who] else { return note("no key seen for \(who) yet") }
            return note("\(who): \(fingerprint(k))" + (changed[who] != nil ? ". Changed, not trusted. /trust \(who) once it matches" : ""))
        case "/trust":
            let hits = whoIs(arg, among: Array(changed.keys))
            guard hits.count == 1 else { return note(whichOne(hits)) }
            let who = hits[0]
            guard let k = changed.removeValue(forKey: who) else { return note("nothing to trust for \(who)") }
            pins[who] = k
            note("trusting \(who)'s new key \(fingerprint(k))")
            return sendPending()
        default: break
        }
        guard let line, !me.isEmpty else { return note("not connected yet: looking for other Macs running Psst") }
        if room.hasPrefix("@"), ["/nick", "/invite", "/accept"].contains(parts[0])
            || parts[0] == "/room" && arg.lowercased().hasPrefix("member") {
            return note("that works in rooms, not DMs. /leave goes back to #\(rooms.contains(roomBeforeDM) ? roomBeforeDM : "public")")
        }
        switch parts[0] {
        case "/room":  // create [room name] [type] [desc] · [room name] set [name|desc|password|type] [new] · member [list|kick|ban] [username]
            let what = arg.split(separator: " ").first?.lowercased() ?? ""
            if what == "create" {
                let a = createArgs(String(arg.dropFirst(6)))
                guard !a.room.isEmpty else { return note("/room create [room name] [type] [desc]") }
                guard !reservedRooms.contains(a.room) else { return note("#\(a.room) can't be a room name") }
                return line.send(Msg(t: "create", room: a.room, descs: a.desc.isEmpty ? nil : [a.room: a.desc], types: [a.room: a.type]))
            }
            if what == "member" {  // list: an empty list falls through to here
                let w = arg.split(separator: " ").dropFirst().map(String.init), act = w.first?.lowercased() ?? "list"
                if act == "list" { return note("#\(room): " + guide.members.joined(separator: ", ")) }
                guard act == "kick" || act == "ban", w.count > 1 else { return note("/room member [list|kick|ban] [username]") }
                return line.send(Msg(t: act, room: room, text: w[1]))
            }
            guard let e = roomEdit(arg, current: room) else {
                return note("/room create [room name] · /room [room name] set [name|desc|password|type] [new] · /room member [list|kick|ban] [username]")
            }
            switch e.field {
            case "name": line.send(Msg(t: "rename", room: e.room, text: clean(e.value, lower: true)))
            case "desc": line.send(Msg(t: "desc", room: e.room, text: unquote(Substring(e.value))))
            case "password" where !e.value.isEmpty: line.send(Msg(t: "pass", room: e.room, text: roomPass(e.value)))
            case "type" where Int(e.value).map(typeNames.indices.contains) == true: line.send(Msg(t: "type", room: e.room, text: e.value))
            case "type": note("types: " + typeList)
            default: note("/room [room name] set [name|desc|password|type] [new]")
            }
        case "/browse": note(openRooms.isEmpty ? "No rooms yet. /room create [room name] to make a room." : "rooms: " + openRooms.keys.sorted().map { "#" + $0 }.joined(separator: ", "))
        case "/join":  // /join [room name] [password]
            let w = arg.split(separator: " ", maxSplits: 1).map(String.init), r = w.isEmpty ? "public" : clean(w[0], lower: true)
            if r == "public" || rooms.contains(r) { setRoom(r); note("now in #\(r)") }  // already in: just switch
            else { line.send(Msg(t: "join", room: r, text: w.count > 1 ? roomPass(w[1]) : nil)) }
        case "/request": line.send(Msg(t: "request", room: arg))
        case "/accept":  // this room if anyone is asking here, else the room of the latest request
            line.send(Msg(t: "accept", room: requests[room]?.isEmpty == false ? room : lastAsked ?? room, text: arg))
        case "/nick": line.send(Msg(t: "alias", room: room, text: arg))
        case "/invite": line.send(Msg(t: "invite", room: room, text: arg))
        case "/ping":  // in a DM, just /ping: them
            let dm = room.hasPrefix("@") ? String(room.dropFirst()) : nil
            line.send(Msg(t: "ping", room: dm == nil ? room : nil, text: arg.isEmpty ? dm ?? "" : arg))
        case "/dm": if let problem = dmCommand(arg) { note(problem) }
        case "/timer":  // in a DM: when its messages disappear, on both Macs
            guard room.hasPrefix("@") else { return note("/timer works in a DM. /dm [username] first") }
            let who = String(room.dropFirst()), w = arg.lowercased() == "off" ? "never" : arg.lowercased()
            guard let t = dmTimes.first(where: { $0.word == w }) else {
                return note((arg.isEmpty ? "DMs with \(shown(who)) \(timerText(dmTimer(who).ttl)). " : "") + "/timer 1h, 1d, 1w, 4w or never")
            }
            setDMTimer(who, t.ttl, at: Date().timeIntervalSince1970)
            if let problem = sendDM("", to: who) { note(problem) }
        case "/reply":
            guard !arg.isEmpty else { return note("/reply [message]. Or hover over a message and click Reply") }
            guard let to = replyTo ?? lastHeard[room] else { return note("nothing in \(room.hasPrefix("@") ? "this DM" : "#" + room) to reply to yet") }
            replyTo = nil
            setRoom(room)
            say(quoteLine(to.from, to.text) + "\n" + emojify(arg), in: to.room)
        case "/react":
            let e = arg.isEmpty ? "👍" : emojify(arg)
            guard isEmoji(e) else { return note("/react [emoji], like /react :heart:") }
            guard let to = lastHeard[room] else { return note("nothing in \(room.hasPrefix("@") ? "this DM" : "#" + room) to react to yet") }
            say(e, in: room, kind: "react", re: to.key)
        case "/undo":
            guard let ts = myLast[room], Date().timeIntervalSince1970 - ts <= 30 else { return note("nothing to undo: only your last message, within 30 s") }
            if room.hasPrefix("@") { say("", in: room, kind: "undo", re: "\(ts) \(me)") }
            else if !oldHost() { line.send(Msg(t: "unsay", room: room, ts: ts)) }
        case "/poll": if let problem = pollCommand(arg) { note(problem) }
        case "/roll", "/flip":  // in a DM this Mac rolls: the host can't see in
            let what = parts[0] == "/flip" ? "flip" : arg
            if room.hasPrefix("@") { say(rollText(me, what), in: room) } else if !oldHost() { line.send(Msg(t: "roll", room: room, text: what)) }
        case "/leave" where room.hasPrefix("@"):  // a DM: back to the room I was in
            let back = rooms.contains(roomBeforeDM) ? roomBeforeDM : "public"
            note("left the DM with \(shown(String(room.dropFirst()))). Now in #\(back)")
            setRoom(back)
        case "/leave": line.send(Msg(t: "leave", room: room, text: arg.lowercased() == "silent" ? "silent" : nil))
        case "/status":
            guard let n = statusArg(arg) else { return note("you're \(statusNames[myStatus]). /status 0 online · 1 do not disturb · 2 invisible") }
            setStatus(n)
        case "/online":
            let hits = whoIs(arg, among: roster)
            note(arg.isEmpty ? "online: " + roster.map(listed).joined(separator: ", ")
                 : hits.allSatisfy(roster.contains) ? hits.map(listed).joined(separator: ", ") + (hits.count == 1 ? " is online" : " are online") : "no one online named \(arg)")
        case _ where s.hasPrefix("/"): note("no command \(parts[0]). /help lists them all")
        default:
            menu = nil  // a message sent: an open list (/online…) is done
            let quote = replyTo.map { quoteLine($0.from, $0.text) + "\n" } ?? ""  // a message's Reply button
            if replyTo != nil { replyTo = nil; setRoom(room) }
            say(quote + emojify(s), in: room)
        }
    }
}

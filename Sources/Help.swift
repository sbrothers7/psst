import AppKit
import SwiftUI

// MARK: - Help page (/help, the menu's Help…)
//
// More than the guide's one line: what each command does in full, with examples, then keys, typing and symbols.
// Each command's format and one-line help come from `commands`; the selftest checks every command is here once.

let helpGroups: [(title: String, names: [String])] = [
    ("People", ["/online", "/status", "/ping", "/friend", "/block"]),
    ("Rooms", ["/room", "/browse", "/join", "/request", "/accept", "/invite", "/leave", "/nick"]),
    ("Chat", ["/dm", "/timer", "/reply", "/react", "/undo", "/poll", "/roll", "/flip", "/messages", "/clear"]),
    ("Keys and trust", ["/key", "/trust"]),
    ("App", ["/help", "/settings", "/uptime", "/version", "/quit"]),
]

/// Markdown: `code` and **bold** show as such.
let commandDetails: [String: (text: String, examples: [String])] = [
    "/online": ("Lists everyone online, friends first. Pick someone to friend, ping or block them. With a username, says whether they're online.",
                ["/online", "/online ana"]),
    "/status": ("`0` online. `1` do not disturb: no pings or mention sounds. `2` invisible: hidden from the online list. `dnd` and `invisible` work too.",
                ["/status 1", "/status dnd"]),
    "/ping": ("Flashes your name on their screen. In a DM, just `/ping`. Once every 5 seconds.",
              ["/ping ana"]),
    "/friend": ("Friends come first in lists and have a ★. `rename` gives a friend a nickname only you see; leave it out to clear it.",
                ["/friend add ana", "/friend rename ana Bestie", "/friend remove ana"]),
    "/block": ("Hides someone's messages, invites, join requests, pings and typing from you. Again to unblock. With no username, lists who's blocked.",
               ["/block ana", "/block"]),
    "/room": ("`create [room name] [type] [desc]` makes a room; types: `0` invite only (default), `1` password, `2` invite or password, `3` open. `set name|desc|password|type` changes a room. `member list` shows who's in it; its creator can `member kick` or `member ban` (again to unban). A room closes when its creator leaves.",
              ["/r c chess 3 \"weekend chess\"", "/room set password hunter2", "/room member kick ana"]),
    "/browse": ("Lists rooms on the network. Pick one to join.",
                ["/browse"]),
    "/join": ("Switches to or joins a room. With no name, back to public.",
              ["/j chess", "/join chess hunter2", "/join"]),
    "/request": ("Asks to join a room; its members can let you in with /accept. Once a minute.",
                 ["/rq chess"]),
    "/accept": ("Lets someone into this room. With no username, the latest request; `all` for everyone.",
                ["/a", "/accept ana", "/accept all"]),
    "/invite": ("Invites someone to this room.",
                ["/i ana"]),
    "/leave": ("Leaves this room; `silent` without telling it. A room closes when its creator leaves. In a DM, goes back to your room.",
               ["/leave", "/leave silent"]),
    "/nick": ("Your name in the room you're in only. With no nickname, clears it.",
              ["/nick Captain", "/nick"]),
    "/clear": ("Clears this room from your screen. Others still see it. Not in DMs.",
               ["/clear"]),
    "/messages": ("`off` (`0`) keeps you online but shows nothing new until `on` (`1`). No argument switches.",
                  ["/m 0", "/messages on"]),
    "/help": ("This page. With a command, opens it at that command.",
              ["/help", "/help room"]),
    "/settings": ("Opens settings.",
                  ["/settings"]),
    "/key": ("Shows a code to compare in person with theirs. Matching codes mean it's really them. With no username, yours.",
             ["/key ana", "/key"]),
    "/trust": ("After Psst warns that someone's key changed, compare /key codes in person, then trust them again.",
               ["/trust ana"]),
    "/dm": ("Talks to one person, privately. With only a name, what you type goes to them until /leave. With a message, sends just that. Messages disappear when the DM's timer runs out (see /timer).",
            ["/dm ana", "/dm ana are you coming?"]),
    "/timer": ("In a DM, sets when messages disappear for both of you: 1 hour, 1 day, 1 week, 4 weeks or never. New DMs use the timer in Settings > Privacy. With nothing after it, shows the current one.",
               ["/timer", "/timer 1d", "/timer never"]),
    "/reply": ("Answers the last message here, quoting it. To answer an earlier one, hover over it and click Reply; Esc stops replying.",
               ["/reply sounds good"]),
    "/react": ("Reacts to the last message here; the same emoji again takes it back. Hover over any message to react to it.",
               ["/react", "/react :heart:"]),
    "/undo": ("Unsends your last message, within 30 seconds of sending it. Or hover over it and click Undo.",
              ["/undo"]),
    "/poll": ("Asks the room a question with 2 to 9 options: a one-word name, a duration (`30s`, `10m`, `2h`; 5 minutes if left out), the question, then the options. Quote anything with spaces. Results show once you've voted. With just the name, it comes back; `close` ends your poll early.",
              ["/poll lunch 10m \"Where to eat?\" pizza \"fish tacos\"", "/poll lunch", "/poll lunch close"]),
    "/roll": ("Rolls a die: 6 sides, or as many as you say, up to 1000.",
              ["/roll", "/roll 20"]),
    "/flip": ("Flips a coin.",
              ["/flip"]),
    "/version": ("Shows your version and whether an update is available.",
                 ["/version"]),
    "/uptime": ("How long the chat has been up, and whether it's verified.",
                ["/uptime"]),
    "/quit": ("Quits Psst. ⌘Q in the chat bar does the same.",
              ["/quit"]),
]

/// The short forms that reach a command, e.g. /r and /r c for /room.
func shortcuts(_ name: String) -> [String] {
    shortForms.filter { $0.value == name }.keys.sorted() + (name == "/room" ? ["/r c"] : [])
}

/// (shown, color of a dot before it, meaning)
func helpTopics(shortcut: String) -> [(title: String, rows: [(key: String, dot: Color?, text: String)])] {
    [("Keys", [(shortcut, nil, "open or close the chat bar"),
               ("Enter", nil, "send; in a list, pick the row"),
               ("Shift + Enter", nil, "new line"),
               ("Tab", nil, "accept the highlighted suggestion"),
               ("↑ ↓", nil, "move through suggestions and lists"),
               ("↑", nil, "edit your last message; after /, recent commands"),
               ("Esc", nil, "back, or close the chat bar"),
               ("⌘Q", nil, "quit")]),
     ("Typing", [("/", nil, "commands (* = required)"),
                 ("#room message", nil, "send to a room you're in and switch to it"),
                 (":name", nil, "emoji, e.g. :smile"),
                 ("**bold** *italic* `code`", nil, "markdown, also ~~strike~~ and [text](link)"),
                 ("@name", nil, "mention someone. Tab completes names and friends' nicknames"),
                 ("name#0412", nil, "picks one person when two share a name"),
                 ("hover a message", nil, "edit, reply, react, or undo yours; Shift: copy, delete"),
                 ("drag a message", nil, "move the overlay; right-click it to lock it in place"),
                 ("≡ in the chat bar", nil, "your DMs and rooms, with what's new")]),
     ("Symbols", [("2", .green, "people online; in a DM, whether they're online. A lock: encrypted room"),
                  ("menu bar icon", .red, "not connected"),
                  ("menu bar icon", .yellow, "connected over direct Wi-Fi"),
                  ("menu bar icon", .blue, "an update is available"),
                  ("★", nil, "a friend"),
                  ("◆", nil, "the creator of the room you're in"),
                  ("name", .green, "online"),
                  ("name", .red, "do not disturb")])]
}

struct HelpView: View {
    let focus: String?, shortcut: String
    @State private var query = ""
    @State private var opened: Set<String> = []  // every section starts folded

    func matches(_ parts: String...) -> Bool { query.isEmpty || parts.contains { $0.localizedCaseInsensitiveContains(query) } }
    func isOpen(_ title: String) -> Bool { !query.isEmpty || opened.contains(title) }  // searching opens everything
    func setOpen(_ title: String, _ open: Bool) { if open { opened.insert(title) } else { opened.remove(title) } }

    /// A section title that folds the section away, and back.
    func header(_ title: String) -> some View {
        Button { setOpen(title, !isOpen(title)) } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .rotationEffect(.degrees(isOpen(title) ? 90 : 0))
                Text(title).font(.title3.weight(.semibold))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!query.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(helpGroups, id: \.title) { group in
                            let shown = group.names.filter { n in
                                let c = commands.first { $0.name == n }!
                                return matches(usage(c), c.help, commandDetails[n]?.text ?? "", shortcuts(n).joined(separator: " "))
                            }
                            if !shown.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    header(group.title)
                                    if isOpen(group.title) {
                                        ForEach(shown, id: \.self) { CommandCard(name: $0, focused: $0 == focus).id($0) }
                                    }
                                }
                            }
                        }
                        ForEach(helpTopics(shortcut: shortcut), id: \.title) { topic in
                            let rows = topic.rows.filter { matches($0.key, $0.text) }
                            if !rows.isEmpty {
                                VStack(alignment: .leading, spacing: 8) {
                                    header(topic.title)
                                    if isOpen(topic.title) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ForEach(rows.indices, id: \.self) { i in
                                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                                HStack(spacing: 4) {
                                                    if let dot = rows[i].dot { Text("●").foregroundColor(dot) }
                                                    Text(rows[i].key).font(.system(.body, design: .monospaced))
                                                }
                                                .frame(width: 170, alignment: .leading)
                                                Text(rows[i].text).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor)))
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .onAppear {  // /help room: its section opens, and it scrolls there
                    guard let focus, let group = helpGroups.first(where: { $0.names.contains(focus) }) else { return }
                    setOpen(group.title, true)
                    DispatchQueue.main.async { proxy.scrollTo(focus, anchor: .top) }
                }
            }
        }
        .frame(minWidth: 480, minHeight: 360)
    }
}

struct CommandCard: View {
    let name: String, focused: Bool

    var body: some View {
        let c = commands.first { $0.name == name }!, d = commandDetails[name]
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(usage(c)).font(.system(.body, design: .monospaced).weight(.semibold))
                Spacer()
                if !shortcuts(name).isEmpty {
                    Text(shortcuts(name).joined(separator: "  ")).font(.system(.callout, design: .monospaced)).foregroundColor(.secondary)
                }
            }
            Text(LocalizedStringKey(d?.text ?? c.help)).fixedSize(horizontal: false, vertical: true)
            ForEach(d?.examples ?? [], id: \.self) { Text($0).font(.system(.callout, design: .monospaced)).foregroundColor(.secondary) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: focused ? 2 : 1))
    }
}

extension App {
    /// Opens the help page, scrolled to `command` (a full name such as /room) if given.
    func showHelp(_ command: String? = nil) {
        if helpWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 680), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "Psst Help"
            w.center()
            helpWindow = w
        }
        helpWindow!.contentView = NSHostingView(rootView: HelpView(focus: command, shortcut: shortcut))
        NSApp.activate(ignoringOtherApps: true)
        helpWindow!.makeKeyAndOrderFront(nil)
    }

    @objc func openHelp() { showHelp() }
}

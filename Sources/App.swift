import AppKit
import Carbon.HIToolbox
import Network

// MARK: - Chat shortcut

/// Carbon modifier mask and label ("⌃⌥Space") for a key press. nil without ⌃ or ⌥: plain or ⌘ keys are other apps' shortcuts.
func hotKeySpec(_ f: NSEvent.ModifierFlags, key: Int, chars: String) -> (mods: Int, label: String)? {
    guard f.contains(.control) || f.contains(.option) else { return nil }
    let on = [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
        .filter { f.contains($0.0) }
    let names = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫"]  // ponytail: F-keys show as a blank glyph
    return (on.reduce(0) { $0 | $1.1 }, on.map(\.2).joined() + (names[key] ?? chars.uppercased()))
}

// MARK: - Client app

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSTextFieldDelegate, NSWindowDelegate {
    let d = UserDefaults.standard
    var server: Server?
    var line: Line?
    var browser: NWBrowser?
    var hosts: [NWBrowser.Result] = [], attempts = 0
    var netAds: [String: HostAd] = [:] { didSet { showState() } }  // network address -> the Mac that answered there
    var probing: Set<String> = []
    var peerAddrs: [String: Double] {  // network address -> when a Psst was last there (see probePeers)
        get { d.dictionary(forKey: "peerAddrs") as? [String: Double] ?? [:] }
        set { d.set(newValue, forKey: "peerAddrs") }
    }
    var fails: [String: Int] = [:], downUntil: [String: Date] = [:], sleptAt: Date?  // see electHost, onWake
    var viaID = "", viaSince = 0.0, dialed = "", hops = 0  // the host this Mac is on, the Mac it dialled, how far
    var hostVersion: String?  // its Psst; nil: older than 1.3 (see oldHost)
    var warnedHosts: Set<String> = []  // keys of hosts not met before, already warned about (see checkHost)
    var prevRoom = "public", lastSeen = 0.0  // to pick up where we were after reconnecting
    var me = "" { didSet { showState() } }  // "": not connected
    var roster: [String] = [] { didSet { showState() } }  // who's online
    var room = "public", via = "", rooms: Set<String> = [], invited: Set<String> = []  // room "@ana": a DM with ana
    var readKey: [String: String] = [:], readSent: [String: String] = [:]  // DM -> my message they've read; theirs I told them I read
    var roomBeforeDM = "public", savedDMs: [SavedDM] = [], dmsLoaded = false  // /leave goes back to it; see loadDMs
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let trayDot = Dot()  // on the menu bar icon (see showState)
    lazy var stackWidth = stack.widthAnchor.constraint(equalToConstant: barWidth)  // follows Size (applyScale)
    let countDot = NSTextField(labelWithString: "●"), countLabel = NSTextField(labelWithString: "")  // in the chat bar: ● online now
    let roomLock = NSImageView()  // left of the count, in a private (encrypted) room
    var onWiFi: Bool { netAds.isEmpty && onlyWiFi(hosts.filter { ad($0)?.id != server?.id }.map { $0.interfaces.map(\.name) }) }
    let stack = NSStackView(), field = NSTextField(), hintLabel = NSTextField(wrappingLabelWithString: "")  // the guide's header
    let hintList = NSTextView(), hintScroll = NSScrollView()  // the guide's rows; scrolls past 10
    var hintsDrawn = ""  // what the guide last showed and where its pick was: the list scrolls to the pick only when it changes
    let feedDoc = Flipped()
    var seen = Set<String>()  // messages already shown (time + sender), so a replay never repeats one
    var reactions: [String: [String: String]] = [:]  // message key -> who -> their emoji on it
    var polls: [String: Poll] = [:], votes: [String: [String: Int]] = [:]  // poll key -> the poll; who -> option
    var pollWindows: [String: PollPanel] = [:], pollTimer: Timer?  // see showPoll, tickPolls
    var lastPoll: [String: String] = [:], myLast: [String: Double] = [:]  // room -> its latest poll; my latest message (/undo)
    var lastHeard: [String: Said] = [:], replyTo: Said?  // room -> the latest message from someone else; what I'm answering
    var editing: String?  // the key of my message being edited (↑ with nothing typed)
    var sentCommands: [String] = [], cmdPos: Int?  // commands sent this session, oldest first; which one ↑ after / shows
    var unread: [String: Int] = [:] { didSet { showUnread() } }  // room -> messages there since I last switched to it
    var friendLeft: [String: Date] = [:]  // friend -> when they went offline (see cameOnline)
    weak var hoverRow: Row?, hoverBar: NSView?  // the message under the mouse, and its buttons (see updateHover)
    var hoverShift = false  // Shift held: its other buttons
    var switcher: Panel?, switcherAt = NSRect.null, switchMoves = 0  // the rooms and DMs panel (see showSwitcher): where it's going, .null closed
    var switchDMs = false, switchRooms: [String] = [], switchPick = 0, switchKeyed = false  // its list, and the row picked with the arrows
    weak var switchList: NSStackView?
    var switchDrawn = ""  // what it shows, to redraw only on a change
    var loadingOlder = false, olderTried = ""  // a page of a DM coming in (see olderDMs); the DM and message it was before
    let grip = NSImageView(), gripBadge = NSImageView(), ctx = NSMenu()  // gripBadge: unread DMs, on the ≡
    var feed: Panel!, input: Panel!, hints: Panel!
    var suggestions: [Suggestion] = [], pick = 0
    var menu: (source: String, path: [String])?  // open menu: the typed text that lists it, then the rows picked into
    var hotKey: EventHotKeyRef?
    var settings: NSWindow?, helpWindow: NSWindow?
    let box = NSStackView(), welcomeText = NSTextField(wrappingLabelWithString: "")
    let tabs = NSTabView(), peopleBox = NSStackView(), aboutBox = NSStackView()  // settings: Profile is `box`
    let peopleScroll = NSScrollView(), peopleNote = NSTextField(labelWithString: "")
    let nameField = NSTextField(), nameNote = NSTextField(wrappingLabelWithString: "")
    let dmTimerNote = NSTextField(wrappingLabelWithString: "Change a DM's timer with /timer.")
    let lockBox = NSButton(checkboxWithTitle: "Lock overlay position", target: nil, action: nil)
    let trayBox = NSButton(checkboxWithTitle: "Show in menu bar", target: nil, action: nil)
    let loginBox = NSButton(checkboxWithTitle: "Open Psst at login", target: nil, action: nil)
    let updateBox = NSButton(checkboxWithTitle: "Install automatically, checking", target: nil, action: nil)
    let updateLabel = NSTextField(labelWithString: "Psst \(appVersion)")
    let checkButton = NSButton(title: "Check Now", target: nil, action: nil), updateNowButton = NSButton(title: "Update Now", target: nil, action: nil)
    var latest: String? { didSet { showState() } }  // newest version on GitHub, once looked
    var updateWindow: NSWindow?, updateButtons: [NSButton] = []  // see showUpdate
    let updateStatus = NSTextField(labelWithString: "")
    var updateState: String?  // what the updater is doing
    let filterBox = NSButton(checkboxWithTitle: "Hide swearing and NSFW words", target: nil, action: nil)
    let opaqueBox = NSButton(checkboxWithTitle: "Solid bubbles", target: nil, action: nil)
    let animSlider = NSSlider(value: 0.3, minValue: 0, maxValue: 1, target: nil, action: nil), animValue = NSTextField(labelWithString: "")
    let dimSlider = NSSlider(value: 0, minValue: 0, maxValue: 0.8, target: nil, action: nil), dimValue = NSTextField(labelWithString: "")
    let blurSlider = NSSlider(value: 4, minValue: 0, maxValue: 40, target: nil, action: nil), blurValue = NSTextField(labelWithString: "")
    let spreadSlider = NSSlider(value: 50, minValue: 10, maxValue: 200, target: nil, action: nil), spreadValue = NSTextField(labelWithString: "")
    let animOff = NSTextField(labelWithString: "(disabled)")  // by Animation, with Animation length at 0
    let typingBox = NSButton(checkboxWithTitle: "Typing indicators", target: nil, action: nil)
    let mentionBox = NSButton(checkboxWithTitle: "Sound when @mentioned", target: nil, action: nil)
    let showMineBox = NSButton(checkboxWithTitle: "Show my name and picture", target: nil, action: nil)
    let pingsBox = NSButton(checkboxWithTitle: "Allow pings", target: nil, action: nil)
    let scaleSlider = NSSlider(value: 1, minValue: 0.7, maxValue: 1.6, target: nil, action: nil), scaleValue = NSTextField(string: "100")  // type any size between 70 and 160
    let receiveBox = NSButton(checkboxWithTitle: "Receive messages", target: nil, action: nil)
    let saveButton = NSButton(title: "Save", target: nil, action: nil)
    let shortcutButton = NSButton(title: "", target: nil, action: nil)
    var recorder: Any?  // key monitor while a new shortcut is being typed
    var popups: [NSPopUpButton] = []

    var name: String? { d.string(forKey: "name") }  // nil until picked on first launch
    var myStatus: Int { d.integer(forKey: "status") }  // see statusNames
    var shortcut: String { d.string(forKey: "hotKeyLabel") ?? "⌥Space" }
    var myTag: String {  // picked once and kept: others see me as name#tag (see validTag)
        if let t = validTag(d.string(forKey: "tag")) { return t }
        let t = newTag()
        d.set(t, forKey: "tag")
        return t
    }
    var friends: [String] {
        get { d.stringArray(forKey: "friends") ?? [] }
        set { d.set(newValue, forKey: "friends") }
    }
    var friendNames: [String: String] {  // friend -> the nickname I gave them, seen only on this Mac
        get { d.dictionary(forKey: "friendNames") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "friendNames") }
    }
    func shown(_ n: String) -> String { friendNames[n] ?? n }  // above their messages
    func listed(_ n: String) -> String { friendNames[n].map { "\($0) (\(n))" } ?? n }  // in lists, with the username
    lazy var identity = loadIdentity()
    lazy var pairing: PairingEditor = { let e = PairingEditor(); e.isFieldEditor = true; return e }()
    let launched = Date().timeIntervalSince1970  // messages older than this are history
    var themeWatch: NSKeyValueObservation?  // macOS going light or dark, for Theme: Match macOS
    var typers: [String: (label: String, until: Date)] = [:]  // "room name" -> who's typing there, until when
    var busy: [String] = []                  // online people in do not disturb
    var typingSentAt = Date.distantPast, typingRow: Row?, typingTo = ""  // where my last "typing" went, to call it off
    lazy var colors = d.dictionary(forKey: "colors") as? [String: String] ?? [:]  // name -> the color they picked (see noteColor)
    var backdrop: Panel?  // Settings > Appearance > Behind the chat (see showBackdrop)
    var backdropMoves = 0  // a fade-out still going is called off by any newer show
    var feedMoves = 0  // each open or close of the feed; a close's ending checks no open came since
    var feedCap: CGFloat = 480  // how tall the feed grows with the chat bar closed; held on closing so fading rows don't stretch it
    var known: [String: String] = [:]        // name -> latest public key seen from the host
    var members: [String: [String: String]] = [:] { didSet { showState() } }  // private room -> member name -> public key
    var changed: [String: String] = [:]      // name -> new key that doesn't match the remembered one
    var proving: [String: (code: String, key: String)] = [:]  // new name -> what I asked them to prove (see ownerProof)
    var openRooms: [String: Int] = [:]       // private rooms on the network -> people in each
    var locked: Set<String> = []             // rooms that take a password
    var roomDescs: [String: String] = [:]    // room -> description
    var roomTypes: [String: Int] = [:]       // room -> who can get in (see typeNames)
    var asks: [String: [Suggestion]] = [:]   // questions asked as a menu: title -> answers
    var roomOwner: [String: String] = [:]    // room -> its creator
    var roomBans: [String: [String]] = [:]   // room -> who its creator banned
    var pics: [String: String] = [:]        // name -> profile picture (see validPic)
    let picPreview = NSImageView()
    var requests: [String: [String]] = [:]   // room -> people asking to join, latest last
    var lastAsked: String?                   // room of the latest request, for a bare /accept elsewhere
    var nicks: [String: [String: String]] = [:]  // room -> name -> nickname there
    var pins: [String: String] {             // name -> key remembered on first sight (trust on first use)
        get { d.dictionary(forKey: "pins") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "pins") }
    }
    var blocked: [String] {
        get { d.stringArray(forKey: "blocked") ?? [] }
        set { d.set(newValue, forKey: "blocked") }
    }

    /// Opening Psst again while it runs (Finder, Spotlight): settings, the way back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings(welcome: name == nil)
        return false
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        if d.bool(forKey: "invisible") { d.set(2, forKey: "status"); d.removeObject(forKey: "invisible") }  // Psst 1.0 kept a bool
        d.register(defaults: ["cooldown": 10.0, "retention": 600.0, "status": 0, "pings": true, "receive": true, "invites": "everyone",
                              "color": "auto", "picKind": "none", "filter": true, "typing": true, "theme": "dark", "animation": "slide", "animationLength": 0.3, "backdrop": 1, "dimLevel": 0.0, "blurRadius": 4, "blurSpread": 50, "trayIcon": true, "mentionSound": true, "alignMine": "left", "alignOthers": "left", "scale": 1.0, "dmTimer": 604800.0, "autoUpdate": true, "updateEvery": 86400.0, "hotKeyCode": kVK_Space, "hotKeyMods": optionKey, "hotKeyLabel": "⌥Space",
                              "x": f.minX + 12, "y": f.minY + 12])
        NSApp.mainMenu = shortcutMenu()
        buildUI()
        registerHotKey()
        if name == nil { showSettings(welcome: true) }  // first launch: pick a username before anything connects
        updateIfDue(launch: true)
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.updateIfDue() }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.probePeers(); self?.regroup() }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.sleptAt = Date() }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.onWake() }

        let b = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: nil), using: tcp())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.hosts = Array(results)
            self.showState()
            self.regroup()
        }
        b.start(queue: .main)
        browser = b
        startHost()
        probePeers()
    }

    func buildUI() {
        themeWatch = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in DispatchQueue.main.async { self?.applyTheme() } }
        status.button?.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: "Psst")
        status.button?.appearsDisabled = true
        status.isVisible = d.bool(forKey: "trayIcon")
        if let b = status.button {
            trayDot.wantsLayer = true
            trayDot.layer?.cornerRadius = 3.5
            trayDot.translatesAutoresizingMaskIntoConstraints = false
            b.addSubview(trayDot)
            NSLayoutConstraint.activate([trayDot.widthAnchor.constraint(equalToConstant: 7), trayDot.heightAnchor.constraint(equalToConstant: 7),
                                         trayDot.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -1),
                                         trayDot.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -2)])
        }
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        ctx.delegate = self  // right-click menu on the overlay, filled in menuNeedsUpdate

        feed = Panel(NSRect(x: 0, y: 0, width: barWidth, height: 1))  // a column over the chat bar; mine on its right
        feed.canKey = false
        feed.contentView?.wantsLayer = true  // the column slides and fades out as one layer (see showFeed)
        feed.delegate = self
        feed.acceptsMouseMovedEvents = true
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        feedDoc.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: feedDoc.leadingAnchor),
            stack.topAnchor.constraint(equalTo: feedDoc.topAnchor),
            stackWidth,
        ])
        let scroll = FeedScroll(frame: feed.contentView!.bounds)  // scrolls back while the chat bar is open
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        scroll.documentView = feedDoc
        feed.contentView!.addSubview(scroll)
        feed.showHere()
        _ = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .scrollWheel]) { [weak self] _ in self?.updateClickThrough() }
        _ = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel, .flagsChanged]) { [weak self] e in self?.updateClickThrough(); return e }  // Shift: see updateHover

        input = Panel(NSRect(x: 0, y: 0, width: barWidth, height: 28 * uiScale))
        input.delegate = self
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 13 * uiScale)
        field.cell?.wraps = true  // long messages wrap and the bar grows (fitInput); Shift+Enter starts a new line
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.delegate = self
        grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: "Rooms and DMs")
        grip.contentTintColor = .tertiaryLabelColor
        grip.setContentHuggingPriority(.required, for: .horizontal)
        for v in [countDot, countLabel] {  // plain labels: an attributed one loses its width in the stack
            v.font = .systemFont(ofSize: 12 * uiScale)
            v.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            v.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        }
        countLabel.textColor = .secondaryLabelColor
        roomLock.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Encrypted room")
        roomLock.symbolConfiguration = .init(pointSize: 11 * uiScale, weight: .regular)
        roomLock.contentTintColor = .secondaryLabelColor
        roomLock.isHidden = true
        roomLock.setContentHuggingPriority(.required, for: .horizontal)
        let row = NSStackView(views: [grip, field, roomLock, countDot, countLabel])
        row.setCustomSpacing(2, after: countDot)
        row.spacing = 6
        field.topAnchor.constraint(equalTo: row.topAnchor).isActive = true  // the field fills the bar as it grows
        field.bottomAnchor.constraint(equalTo: row.bottomAnchor).isActive = true
        field.setContentHuggingPriority(.defaultLow, for: .vertical)  // or it would shrink the bar to one line
        let p = pill(row)
        p.menu = ctx
        gripBadge.translatesAutoresizingMaskIntoConstraints = false
        p.addSubview(gripBadge)  // on the ≡'s top right corner (see showUnread)
        NSLayoutConstraint.activate([gripBadge.leadingAnchor.constraint(equalTo: grip.trailingAnchor, constant: -6),
                                     gripBadge.bottomAnchor.constraint(equalTo: grip.centerYAnchor, constant: 1)])
        showUnread()
        p.frame = input.contentView!.bounds
        p.autoresizingMask = [.width, .height]
        input.contentView!.addSubview(p)

        hints = Panel(NSRect(x: 0, y: 0, width: barWidth, height: 20))
        hints.canKey = false  // takes the scroll wheel, never the keyboard
        hintLabel.preferredMaxLayoutWidth = barWidth - 20
        hintList.isEditable = false
        hintList.isSelectable = false
        hintList.drawsBackground = false
        hintList.textContainerInset = .zero
        hintList.textContainer?.lineFragmentPadding = 0  // lines up with the header label
        hintScroll.documentView = hintList
        hintScroll.drawsBackground = false
        hintScroll.hasVerticalScroller = true
        hintScroll.scrollerStyle = .overlay
        hintScroll.verticalScrollElasticity = .none
        let hintBox = Flipped()  // header on top, the list scrolling under it (see updateHints)
        hintBox.addSubview(hintLabel)
        hintBox.addSubview(hintScroll)
        let hp = pill(hintBox)
        hp.frame = hints.contentView!.bounds
        hp.autoresizingMask = [.width, .height]
        hints.contentView!.addSubview(hp)

        applyLock()
        layout()
        setRoom("public")
        showState()
    }

    /// The menu bar dot (see trayDotColor) and the chat bar's online count: the room's inside a private room; in a DM, their status.
    func showState() {
        let color = trayDotColor(connected: !me.isEmpty, wifiOnly: onWiFi, update: updateText(latest, state: nil).canUpdate && !updateSkipped)
        trayDot.isHidden = color == nil
        trayDot.layer?.backgroundColor = color?.cgColor
        let inRoom = room != "public", dm = room.hasPrefix("@") ? String(room.dropFirst()) : nil
        let n = inRoom ? members[room]?.count ?? 0 : roster.count
        roomLock.isHidden = !inRoom
        roomLock.toolTip = dm == nil ? "This room is end-to-end encrypted" : "Direct messages are end-to-end encrypted"
        if let dm {  // in a DM: how they are, as /status names it (invisible people show offline)
            let on = roster.contains(dm), dnd = busy.contains(dm)
            countDot.textColor = !on ? .tertiaryLabelColor : dnd ? .systemRed : .systemGreen
            countLabel.stringValue = !on ? "offline" : statusNames[dnd ? 1 : 0]
            countLabel.toolTip = "\(shown(dm)) is " + (on && dnd ? "in " : "") + countLabel.stringValue
            return
        }
        countDot.textColor = me.isEmpty ? .tertiaryLabelColor : .systemGreen
        countLabel.stringValue = "\(n)"
        countLabel.toolTip = inRoom ? "\(n) online in #\(room)" : "\(n) online now"
    }

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? App)?.toggleInput() }
            return noErr
        }, 1, &spec, nil, nil)
        if !bindHotKey(d.integer(forKey: "hotKeyCode"), d.integer(forKey: "hotKeyMods")) {
            show("\(shortcut) is taken by another app; pick another in Settings", dim: true)
        }
    }

    /// Swaps the global shortcut. false if another app already holds that key.
    func bindHotKey(_ code: Int, _ mods: Int) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        return RegisterEventHotKey(UInt32(code), UInt32(mods), EventHotKeyID(signature: 0x50535354, id: 1),
                                   GetApplicationEventTarget(), 0, &hotKey) == noErr
    }

    // MARK: Position (drag any bubble; everything moves together)

    var anchor: NSPoint {  // bottom-left of the input bar; hints and feed sit above it
        get { NSPoint(x: d.double(forKey: "x"), y: d.double(forKey: "y")) }
        set { d.set(newValue.x, forKey: "x"); d.set(newValue.y, forKey: "y") }
    }

    func layout() {
        input.setFrameOrigin(anchor)
        hints.setFrameOrigin(NSPoint(x: anchor.x, y: anchor.y + input.frame.height + 4))
        feed.setFrameOrigin(NSPoint(x: anchor.x, y: anchor.y + input.frame.height + 8))
        if switcherAt != .null, let p = switcher {
            p.setFrameOrigin(NSPoint(x: anchor.x, y: anchor.y + input.frame.height + 4))
            switcherAt.origin = p.frame.origin
        }
        placeBackdrop()
    }

    /// The chat bar grows with what's typed (up to ~8 lines), so a long message shows whole instead of scrolling sideways.
    func fitInput() {
        let t = field.stringValue, cell = field.cell!.copy() as! NSCell
        cell.stringValue = t.isEmpty || t.hasSuffix("\n") ? t + " " : t  // a new line just started counts
        let h = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.bounds.width, height: 10000)).height
        let height = min(max(28 * uiScale, ceil(h) + 10), 150 * uiScale)
        guard abs(input.frame.height - height) > 0.5 || abs(input.frame.width - barWidth) > 0.5 else { return }
        input.setFrame(NSRect(origin: anchor, size: NSSize(width: barWidth, height: height)), display: true)
        layout()
    }

    func windowDidMove(_ n: Notification) {
        guard let w = n.object as? NSWindow, w === feed || w === input else { return }
        let a = w === feed ? NSPoint(x: w.frame.minX, y: w.frame.minY - input.frame.height - 8) : w.frame.origin
        guard a != anchor else { return }
        anchor = a
        layout()
    }

    func applyLock() {
        let locked = d.bool(forKey: "locked")
        updateClickThrough()  // locked = messages are click-through
        grip.toolTip = "Rooms and DMs" + (locked ? "" : " · drag to move")
    }

    @objc func toggleLock() {
        d.set(!d.bool(forKey: "locked"), forKey: "locked")
        applyLock()
    }

    @objc func resetPosition() {
        d.removeObject(forKey: "x")
        d.removeObject(forKey: "y")
        layout()
    }

    // MARK: Feed

    func show(_ text: String, dim: Bool = false) { show(styled(text, dim: dim)) }

    /// A note from Psst or the host: a plain bubble on the left, kept with the room or DM I was in when it came.
    func show(_ text: NSAttributedString) { addRow(bubble(text), right: false, ts: Date().timeIntervalSince1970, room: room) }

    /// A chat message: the name (and picture, if they set one) above the bubble; mine tinted. Each side is a setting.
    /// `raw`: the text as sent. `dm`: who a direct message is with.
    @discardableResult func showMessage(_ m: Msg, text: NSAttributedString, raw: String = "",
                                        dm: String? = nil, keep: Bool = false) -> Row {
        let from = m.from ?? "?", mine = from == me, r = m.room ?? "public"
        let dm = dm ?? (r.hasPrefix("@") ? String(r.dropFirst()) : nil)  // a poll in a DM comes with its room as "@ana"
        let right = d.string(forKey: mine ? "alignMine" : "alignOthers") == "right"
        let col = NSStackView()
        col.orientation = .vertical
        col.alignment = right ? .trailing : .leading
        col.spacing = 2
        let head = NSMutableAttributedString(), withMine = !mine || d.bool(forKey: "showMine")  // Settings: my name and picture too
        let color = m.color ?? colorOf(from)  // a DM from Psst 1.3.0 has none: what they picked last
        if withMine {  // name, its #tag dimmed (not after a nickname), ◆ for the room's creator
            let alias = friendNames[from] ?? m.nick, (plain, tag) = splitTag(from)
            head.append(NSAttributedString(string: alias ?? plain, attributes: [.font: NSFont.systemFont(ofSize: 11 * uiScale, weight: .semibold), .foregroundColor: readable(nameColor(from, color))]))
            if alias == nil, let tag { head.append(NSAttributedString(string: "#" + tag, attributes: [.font: NSFont.systemFont(ofSize: 11 * uiScale, weight: .light), .foregroundColor: NSColor.tertiaryLabelColor])) }
            if r != "public" && roomOwner[r] == from { head.append(NSAttributedString(string: " ◆", attributes: [.font: NSFont.systemFont(ofSize: 11 * uiScale), .foregroundColor: readable(nameColor(from, color))])) }
        }
        if r != "public", dm == nil { head.append(NSAttributedString(string: (head.length > 0 ? " · " : "") + "#" + r, attributes: [.font: NSFont.systemFont(ofSize: 11 * uiScale), .foregroundColor: NSColor.secondaryLabelColor])) }
        if let dm { head.append(NSAttributedString(string: (head.length > 0 ? " · " : "") + (mine ? "to \(shown(dm))" : "direct"), attributes: [.font: NSFont.systemFont(ofSize: 11 * uiScale), .foregroundColor: NSColor.secondaryLabelColor])) }
        var views: [NSView] = head.length > 0 ? [NSTextField(labelWithAttributedString: head)] : []
        if withMine, let img = (mine ? myPic : pics[from]).flatMap({ avatarImage($0, name: from, color: nameColor(from, color), side: 20 * uiScale) }) {
            let v = NSImageView(image: img)
            v.widthAnchor.constraint(equalToConstant: 20 * uiScale).isActive = true
            v.heightAnchor.constraint(equalToConstant: 20 * uiScale).isActive = true
            views.insert(v, at: right ? views.count : 0)  // on the outer side
        }
        let line = NSStackView(views: views)  // the header
        line.spacing = 5
        if !views.isEmpty { col.addArrangedSubview(line) }
        col.addArrangedSubview(bubble(text, tint: mine))
        let row = addRow(col, right: right, ts: m.ts ?? Date().timeIntervalSince1970, keep: keep, room: dm.map { "@" + $0 } ?? r)
        (row.msg, row.text, row.col, row.head) = (m, raw, col, views.isEmpty ? nil : line)
        fitFeed()  // again: its header may hide (see groupRows)
        return row
    }

    func bubble(_ text: NSAttributedString, tint: Bool = false) -> Bubble {
        let label = Plain(wrappingLabelWithString: "")
        label.attributedStringValue = text
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 245 * uiScale  // room beside it for its buttons (see messageButtons)
        let b = pill(label)
        b.menu = ctx
        if tint {  // mine: the accent color through the blur
            let t = NSView(frame: b.bounds)
            t.autoresizingMask = [.width, .height]
            t.wantsLayer = true
            t.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor
            b.addSubview(t, positioned: .above, relativeTo: b.solid)  // over the solid color, under the text
        }
        return b
    }

    /// Adds a feed row in time order, so history replayed from the host slots in above newer rows.
    /// `keep`: it never fades (typing). `room`: the room or DM it's in; with the chat bar open only that one's show.
    /// Messages from before this launch (history, saved DMs) wait for the chat bar instead of popping up.
    @discardableResult func addRow(_ content: NSView, right: Bool, ts: Double, keep: Bool = false, room: String? = nil) -> Row {
        let row = Row()
        (row.ts, row.keep, row.shownAt, row.right, row.room) = (ts, keep, Date().timeIntervalSince1970, right, room)
        row.wantsLayer = true
        row.isHidden = loadingOlder || !keep && (input.isVisible ? !here(row) : ts < launched - 5)  // 5: the host's clock may be a little off
        if row.isHidden { row.shownAt = 0 }  // never popped up, so nothing to stay for (see showFeed)
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: row.topAnchor),
            content.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            right ? content.trailingAnchor.constraint(equalTo: row.trailingAnchor) : content.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            right ? content.leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor)
                 : content.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
        ])
        let rows = stack.arrangedSubviews, at = rows.firstIndex { (($0 as? Row)?.ts ?? 0) > ts }
        stack.insertArrangedSubview(row, at: at ?? rows.count)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        while stack.arrangedSubviews.count > 300 {  // the oldest goes, from elsewhere first: not a page of this DM just loaded
            drop(stack.arrangedSubviews.first { ($0 as? Row).map { $0.room != room && $0.room != nil } ?? true } ?? stack.arrangedSubviews[0])
        }
        if !input.isVisible { feedCap = 480 }
        fitFeed()
        if !keep, !row.isHidden, at == nil { animateRow(row) }  // the newest; not history slotting in above it, or typing
        if !keep, !row.isHidden, !input.isVisible { fade(row) }
        return row
    }

    /// Whether a message sent at `ts` in room `r` was cleared from here with /clear.
    func cleared(_ r: String, _ ts: Double?) -> Bool { (ts ?? .infinity) <= (d.dictionary(forKey: "cleared")?[r] as? Double ?? 0) }

    /// Whether `row` belongs in the room or DM I'm in: its messages and notes, and typing, which is everywhere.
    func here(_ row: Row) -> Bool { row.room == nil || row.room == room }

    /// Messages stay. With the chat bar closed, each shows for a few seconds (Settings > Chat), then hides until the
    /// bar opens again, scrolled to the newest.
    func fade(_ row: Row, after wait: Double? = nil) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (wait ?? d.double(forKey: "cooldown"))) { [weak self, weak row] in
            guard let self, let row, !row.isHidden, !self.input.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = animates ? animLength : 0; row.animator().alphaValue = 0 }) { [weak self, weak row] in
                guard let self, let row, !self.input.isVisible else { return }  // opened meanwhile: showFeed brought it back
                row.isHidden = true
                self.fitFeed()
            }
        }
    }

    /// The chat bar opened: every message back, the ones in view coming in one after another, newest first (Settings >
    /// Appearance > Animation). Closed: the column goes back in, unless a message is still in its few seconds; then those
    /// stay until theirs are up and the rest go at once. Core Animation only, nothing waiting on a completion: hundreds
    /// of those, each laying the feed out again, held up the shortcut when pressed quickly.
    /// How long the chat column takes to close. With Slide it's one speed, so a short column doesn't crawl.
    var closeLength: Double { animStyle == "slide" ? animLength * min(max(feed.frame.height / 320, 0.25), 1) : animLength }

    func showFeed(_ open: Bool) {
        feedMoves += 1
        let move = feedMoves, rows = stack.arrangedSubviews.compactMap { $0 as? Row }.filter { !$0.keep }
        let now = Date().timeIntervalSince1970, cool = d.double(forKey: "cooldown")
        feedDoc.enclosingScrollView?.hasVerticalScroller = false  // back until they scroll up again
        if open {
            feed.contentView?.layer?.removeAnimation(forKey: "feed")  // a close still going
            for row in rows { (row.isHidden, row.alphaValue) = (!here(row), 1) }
            fitFeed()
            feedDoc.layoutSubtreeIfNeeded()
            let inView = rows.filter { !$0.isHidden && $0.convert($0.bounds, to: feedDoc).intersects(feedDoc.visibleRect) }
            for (i, row) in inView.reversed().enumerated() { animateRow(row, after: Double(i) * animLength / 10) }
            return
        }
        feedCap = feed.frame.height  // what was showing goes where it is
        let shown = rows.filter { !$0.isHidden }, staying = shown.filter { $0.shownAt + cool > now }
        guard staying.isEmpty, animates, !shown.isEmpty else {  // some stay: the rest in view fade, the column can't move
            feed.contentView?.layer?.removeAnimation(forKey: "feed")
            let inView = shown.filter { animates && $0.convert($0.bounds, to: feedDoc).intersects(feedDoc.visibleRect) }
            for row in shown where !staying.contains(row) { if inView.contains(row) { fade(row, after: 0) } else { row.isHidden = true } }
            staying.forEach { fade($0, after: $0.shownAt + cool - now) }
            return fitFeed()
        }
        let l = feed.contentView?.layer
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, move == self.feedMoves else { return }  // opened again meanwhile
            shown.forEach { $0.isHidden = true }
            l?.removeAnimation(forKey: "feed")  // there for messages that come next
            self.fitFeed()
        }
        let out = CABasicAnimation(keyPath: "opacity")
        (out.fromValue, out.toValue) = (1, 0)
        var parts: [CAAnimation] = [out]
        if animStyle == "slide" {  // the column as one layer, down under the window's bottom edge, into the chat bar
            let y = CABasicAnimation(keyPath: "transform.translation.y")
            (y.fromValue, y.toValue) = (0, -feed.frame.height)
            parts.append(y)
        }
        let g = CAAnimationGroup()
        g.animations = parts
        g.duration = closeLength
        g.timingFunction = CAMediaTimingFunction(name: .easeIn)
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false  // stays gone until the completion hides the rows
        l?.add(g, forKey: "feed")
        CATransaction.commit()
    }

    /// One message coming in, `after` seconds from now: it fades in and, with Slide, comes up from below and in from
    /// its own side, left or right as it's aligned. A quarter of Animation length, which the column's close takes whole.
    /// Invisible until it starts.
    func animateRow(_ row: Row, after delay: Double = 0) {
        guard animates, let l = row.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        (fade.fromValue, fade.toValue) = (0, 1)
        var parts: [CAAnimation] = [fade]
        if animStyle == "slide" {
            let s = 24 * uiScale, move = CABasicAnimation(keyPath: "transform.translation")
            move.fromValue = NSValue(size: NSSize(width: row.right ? s : -s, height: row.superview?.isFlipped == true ? s : -s))  // -y: down in the stack
            move.toValue = NSValue(size: .zero)
            parts.append(move)
        }
        let g = CAAnimationGroup()
        g.animations = parts
        g.duration = animLength / 4
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        g.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) + delay
        g.fillMode = .backwards
        l.add(g, forKey: "in")
    }

    func drop(_ v: NSView) {
        stack.removeArrangedSubview(v)
        v.removeFromSuperview()
        fitFeed()
    }

    /// The feed grows upward with its rows up to a cap, then scrolls. It stays at the newest unless you scrolled up.
    func fitFeed() {
        guard !loadingOlder else { return }
        groupRows()
        feedDoc.layoutSubtreeIfNeeded()  // only what changed; fittingSize laid out every row again, 300 ms with a long chat
        let h = stack.frame.height, shown = max(min(h, input.isVisible ? 320 : feedCap), 1)
        let atEnd = feedDoc.visibleRect.maxY >= feedDoc.frame.height - 4
        feedDoc.frame = NSRect(x: 0, y: 0, width: barWidth, height: h)
        feed.setFrame(NSRect(x: feed.frame.minX, y: feed.frame.minY, width: barWidth, height: shown), display: true)
        if atEnd || !input.isVisible { feedDoc.scroll(NSPoint(x: 0, y: max(h - shown, 0))) }
        updateClickThrough()
        placeBackdrop()
        if switcherAt != .null { drawSwitcher() }  // a new message or count shows there too
    }

    /// One header (name, picture) over a run of messages: a message's hides when the one shown just before it is from
    /// the same sender, in the same room, less than 3 minutes earlier. Those sit closer together.
    func groupRows() {
        var prev: Row?
        for case let row as Row in stack.arrangedSubviews where !row.isHidden {
            let same = prev.map { p in
                p.msg != nil && row.msg != nil && p.msg?.from == row.msg?.from && p.room == row.room && row.ts - p.ts < 180
            } ?? false
            if let h = row.head, h.isHidden != same { h.isHidden = same }
            let gap = same ? 2 : NSStackView.useDefaultSpacing  // set only on a change: each one lays out the whole feed
            if let p = prev, stack.customSpacing(after: p) != gap { stack.setCustomSpacing(gap, after: p) }
            prev = row
        }
    }

    /// Settings > Appearance > Behind the chat: while the chat bar is open, the chat column (1) or the whole screen (2)
    /// behind it blurred and darkened, by one click-through window (a click outside still closes the chat bar).
    /// Around the column the blur fades out over Gradient size: n stacked blur layers adding up inward, each fading in
    /// through a soft mask, so there's no edge. The dim over them fades out the same way.
    func showBackdrop(_ open: Bool) {
        settings?.level = .normal
        backdropMoves += 1
        let move = backdropMoves
        guard open, d.integer(forKey: "backdrop") > 0 else {  // fades out with the chat column
            guard let b = backdrop, b.isVisible else { return }
            return NSAnimationContext.runAnimationGroup({ c in
                (c.duration, c.timingFunction) = (animates ? closeLength : 0, CAMediaTimingFunction(name: .easeIn))
                b.animator().alphaValue = 0
            }, completionHandler: { [weak self] in if move == self?.backdropMoves { b.orderOut(nil) } })  // unless opened again
        }
        let b = backdrop ?? Panel(.zero)
        if backdrop == nil {
            b.canKey = false
            b.ignoresMouseEvents = true
            b.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)  // under the chat, over everything else
            b.contentView?.wantsLayer = true
            backdrop = b
        }
        let whole = d.integer(forKey: "backdrop") == 2, dim = d.double(forKey: "dimLevel"), fade = d.integer(forKey: "blurSpread")
        let blur = d.double(forKey: "blurRadius") / 3, n = 8  // the slider's scale is the window server's blur radius, 3x these
        let layers: [CALayer] = (0..<n).compactMap { k in  // outermost first; each blurs those under it more
            let r = whole ? (k == 0 ? blur : 0) : blur / Double(n) * Double(2 * k + 1).squareRoot()  // adding up to blur
            guard r > 0, let l = blurLayer(r) else { return nil }
            if !whole { l.mask = fadeMask(k, n, fade: fade) }
            return l
        }
        let shade = CALayer()  // the dim, over the blur; around the chat it fades out like the blur, over all of the fade
        shade.backgroundColor = (overlayLight ? NSColor.white : .black).withAlphaComponent(dim).cgColor  // the light theme's lightens
        if !whole { shade.mask = fadeMask(0, 1, fade: fade) }
        b.contentView?.layer?.sublayers = layers + [shade]
        if !b.isVisible { b.alphaValue = 0 }
        b.showHere()
        NSAnimationContext.runAnimationGroup { c in  // fades in as the messages come in (and back, if it was fading out)
            (c.duration, c.timingFunction) = (animates ? animLength : 0, CAMediaTimingFunction(name: .easeOut))
            b.animator().alphaValue = 1
        }
        if let s = settings, s.isVisible {  // Settings over the dim and blur, to see what its changes do; still under the chat
            s.level = b.level
            s.orderFrontRegardless()
        }
        placeBackdrop()
    }

    func placeBackdrop() {
        guard let b = backdrop, b.isVisible, let screen = input.screen ?? NSScreen.main else { return }
        let column = [feed.frame, input.frame, hints.isVisible ? hints.frame : .null, switcherAt].reduce(NSRect.null) { $0.union($1) }  // the fade starts at its edges
        let fade = CGFloat(d.integer(forKey: "blurSpread"))  // Settings > Appearance > Gradient size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        b.setFrame(d.integer(forKey: "backdrop") == 1 ? column.insetBy(dx: -fade, dy: -fade) : screen.frame, display: false)
        for l in b.contentView?.layer?.sublayers ?? [] {
            l.frame = CGRect(origin: .zero, size: b.frame.size)
            l.mask?.frame = l.bounds
        }
        CATransaction.commit()
    }

    /// The feed is a full-width column, but only its bubbles take the mouse (to drag, hover, or right-click); the rest is
    /// click-through to whatever is behind. With the chat bar open it takes the mouse anywhere over it, to scroll.
    func updateClickThrough() {
        let p = NSEvent.mouseLocation
        var over = feed.frame.contains(p) && feed.alphaValue > 0 && (input.isVisible || !d.bool(forKey: "locked"))  // 0: under the rooms and DMs panel
        if over, !input.isVisible {
            var v = feed.contentView?.hitTest(feed.convertPoint(fromScreen: p))
            while let x = v, !(x is Bubble || x is IconButton) { v = x.superview }
            over = v != nil
        }
        if feed.ignoresMouseEvents == over { feed.ignoresMouseEvents = !over }
        updateHover()
    }

}

/// A menu row with its #tags grey and thin. Colors set here stay, even on a greyed-out row, so it sets its own grey.
func menuText(_ s: String, enabled: Bool) -> NSMutableAttributedString {
    let font = NSFont.menuFont(ofSize: 0)
    let t = NSMutableAttributedString(string: s, attributes: [.font: font, .foregroundColor: enabled ? NSColor.labelColor : NSColor.disabledControlTextColor])
    dimTags(t, size: font.pointSize)
    return t
}

extension App {
    // MARK: Menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult func add(_ title: String, _ action: Selector? = nil, _ obj: Any? = nil, on: Bool = false, indent: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self
            i.representedObject = obj
            i.state = on ? .on : .off
            i.indentationLevel = indent ? 1 : 0
            menu.addItem(i)
            return i
        }
        if menu === ctx {
            add("Lock position", #selector(toggleLock), on: d.bool(forKey: "locked"))
            add("Reset position", #selector(resetPosition))
            return
        }
        let wifi = onWiFi
        if wifi { add("Network Access Blocked: Psst is using Wi-Fi, Mac to Mac (about 30 m each)") }
        let top = me.isEmpty ? "Looking for other machines…" : "\(me) in #\(room) · \(via)"
        add(top).attributedTitle = menuText(top, enabled: false)
        add("Write…   \(shortcut)", #selector(toggleInput))
        add("Receive messages", #selector(toggleReceive), on: d.bool(forKey: "receive"))
        menu.addItem(.separator())

        let others = roster.filter { $0 != me }
        add((wifi ? "Online (discovered)" : "Online") + " · \(roster.count)" + (room == "public" ? "" : ": click to invite to #\(room)"))
        for n in others {  // ★ friend, ◆ this room's creator, red dot: do not disturb
            let i = add((friends.contains(n) ? "★ " : "") + listed(n) + (room != "public" && roomOwner[room] == n ? " ◆" : ""),
                        room == "public" ? nil : #selector(invite(_:)), n, indent: true)
            let t = menuText(i.title, enabled: room != "public")
            if busy.contains(n) { t.append(NSAttributedString(string: " ●", attributes: [.font: NSFont.menuFont(ofSize: 0), .foregroundColor: NSColor.systemRed])) }
            i.attributedTitle = t
        }
        menu.addItem(.separator())

        add("Settings…", #selector(openSettings))
        add("Help…", #selector(openHelp))
        if updateText(latest, state: nil).canUpdate { add("Update available: \(latest!)…", #selector(showUpdate)) }
        else { add("Psst \(appVersion) · auto update: " + (d.bool(forKey: "autoUpdate") ? "on" : "off")) }
        menu.addItem(NSMenuItem(title: "Quit Psst", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}

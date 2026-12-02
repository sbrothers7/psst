import AppKit
import CryptoKit

// MARK: - Updates: signed GitHub releases

let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
let repo = "https://github.com/sbrothers7/psst"
let releases = repo + "/releases/latest/download/"  // not the API: no rate limit when many Macs share one IP
let updateKey = "Oyw6t/z9rkWjGdtYZdOm8b3eekjGoH1HCViAYbINriA="  // Ed25519 public key; the private half never leaves the release Mac (~/.config/psst/update.key)

/// "…/releases/tag/v1.4.0" → "1.4.0": github.com/…/releases/latest redirects to the latest release's tag, so a HEAD
/// request gives the version without downloading anything. nil when there's no release (it lands on /releases).
func tagVersion(_ url: URL?) -> String? {
    guard let u = url, u.pathComponents.suffix(2).first == "tag" else { return nil }
    let tag = u.lastPathComponent
    return tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
}

func isNewer(_ v: String, than current: String) -> Bool {
    v.trimmingCharacters(in: .whitespacesAndNewlines).compare(current, options: .numeric) == .orderedDescending
}

/// Only zips signed by the release key may install, so a hijacked GitHub account can't push code to every Mac.
func verified(_ data: Data, sig: Data, key: String = updateKey) -> Bool {
    guard let k = Data(base64Encoded: key).flatMap({ try? Curve25519.Signing.PublicKey(rawRepresentation: $0) }),
          let s = Data(base64Encoded: String(decoding: sig, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    else { return false }
    return k.isValidSignature(s, for: data)
}

/// The Updates line in Settings, and whether Update Now applies. `state`: something under way ("Checking…").
func updateText(_ latest: String?, state: String?, current: String = appVersion) -> (text: String, canUpdate: Bool) {
    if let state { return (state, false) }
    guard let latest else { return ("Psst \(current)", false) }
    return isNewer(latest, than: current) ? ("Update available: \(latest)", true) : ("Psst \(current) is up to date", false)
}

/// What's new between `current` and `latest`, from CHANGELOG.md (a "## 1.3.0" line, then that version's notes),
/// in the file's order: newest first.
func changes(_ md: String, from current: String, to latest: String) -> [(version: String, notes: String)] {
    var all: [(version: String, lines: [String])] = []
    for line in md.components(separatedBy: .newlines) {
        if line.hasPrefix("## ") {
            let v = line.dropFirst(3).split(separator: " ").first.map(String.init) ?? ""
            all.append((v.hasPrefix("v") ? String(v.dropFirst()) : v, []))
        } else if !all.isEmpty { all[all.count - 1].lines.append(line) }
    }
    return all.filter { isNewer($0.version, than: current) && !isNewer($0.version, than: latest) }
        .map { ($0.version, $0.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)) }
}

extension App {
    // MARK: Updates

    /// With auto update on, installs once the chosen interval has passed since the last look, across restarts.
    /// On launch it always looks, and asks with the update window instead of installing.
    func updateIfDue(launch: Bool = false) {
        let now = Date().timeIntervalSince1970, last = d.double(forKey: "lastUpdateCheck")
        let due = d.bool(forKey: "autoUpdate") && (now - last >= d.double(forKey: "updateEvery") || now < last)  // now < last: clock moved back
        if due { d.set(now, forKey: "lastUpdateCheck") }
        if due || launch { checkForUpdate(install: due && !launch, ask: launch) }
    }

    /// Asks GitHub for the latest version. When it's newer, `ask` opens the update window, else `install` installs it.
    /// A version skipped in that window is left alone unless asked for by hand (`manual`: Check Now).
    func checkForUpdate(install: Bool, ask: Bool = false, manual: Bool = false) {
        setUpdateState("Checking…")
        var head = URLRequest(url: URL(string: repo + "/releases/latest")!)
        head.httpMethod = "HEAD"
        URLSession.shared.dataTask(with: head) { _, response, _ in  // the version is where it redirects: see tagVersion
            let v = tagVersion(response?.url)
            DispatchQueue.main.async {
                if let v { self.latest = v }
                self.setUpdateState(v == nil ? "Couldn't check for updates" : nil)
                guard let v, isNewer(v, than: appVersion), manual || v != self.d.string(forKey: "skippedVersion") else { return }
                if ask || manual { self.showUpdate() } else if install { self.download() }
            }
        }.resume()
    }

    var updateSkipped: Bool { latest != nil && latest == d.string(forKey: "skippedVersion") }

    /// The update window: what's new since this version (CHANGELOG.md from the release), then skip it or install it.
    @objc func showUpdate() {
        guard let v = latest, isNewer(v, than: appVersion) else { return }
        updateWindow?.close()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 340), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = "Psst Update"
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 56).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 56).isActive = true
        let title = NSTextField(labelWithString: "Psst \(v) is out")
        title.font = .boldSystemFont(ofSize: 15)
        let sub = NSTextField(labelWithString: "You have \(appVersion). Here's what changed:")
        sub.textColor = .secondaryLabelColor
        let head = NSStackView(views: [title, sub])
        head.orientation = .vertical
        head.alignment = .leading
        head.spacing = 3
        let top = NSStackView(views: [icon, head])
        top.spacing = 12
        let scroll = NSTextView.scrollableTextView()
        let notes = scroll.documentView as! NSTextView
        notes.isEditable = false
        notes.textContainerInset = NSSize(width: 6, height: 6)
        notes.string = "Loading…"
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: 200).isActive = true
        updateStatus.stringValue = ""
        updateStatus.textColor = .secondaryLabelColor
        let skip = NSButton(title: "Skip this version", target: self, action: #selector(skipUpdate))
        let go = NSButton(title: "Install and restart Psst", target: self, action: #selector(updateNow))
        go.keyEquivalent = "\r"
        updateButtons = [skip, go]
        let buttons = NSStackView(views: [updateStatus, NSView(), skip, go])
        let all = NSStackView(views: [top, scroll, buttons])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 14
        all.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        for v in [scroll, buttons] { v.widthAnchor.constraint(equalTo: all.widthAnchor, constant: -40).isActive = true }
        w.contentView = all
        w.setContentSize(NSSize(width: 480, height: all.fittingSize.height))
        w.center()
        updateWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        DispatchQueue.global().async {  // a release asset, like Psst.zip: no API rate limit
            let md = (try? Data(contentsOf: URL(string: releases + "CHANGELOG.md")!)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            let found = changes(md, from: appVersion, to: v)
            DispatchQueue.main.async {
                let text = NSMutableAttributedString()
                for (i, c) in found.enumerated() {
                    text.append(NSAttributedString(string: (i > 0 ? "\n\n" : "") + "Psst \(c.version)\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]))
                    text.append(NSAttributedString(string: c.notes.replacingOccurrences(of: "\n- ", with: "\n• ").replacingOccurrences(of: "^- ", with: "• ", options: .regularExpression),
                                                    attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]))
                }
                if found.isEmpty { text.append(NSAttributedString(string: "No notes for this version. They're at \(repo)/releases", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])) }
                notes.textStorage?.setAttributedString(text)
            }
        }
    }

    @objc func skipUpdate() {
        d.set(latest, forKey: "skippedVersion")
        updateWindow?.close()
        showState()  // no blue dot for it
    }

    func download() {
        setUpdateState("Downloading…")
        DispatchQueue.global().async {
            func get(_ file: String) -> Data? { try? Data(contentsOf: URL(string: releases + file)!) }
            let zip = get("Psst.zip"), sig = get("Psst.zip.sig")
            DispatchQueue.main.async {
                guard let zip, let sig else { return self.setUpdateState("Download failed") }
                self.setUpdateState(nil)
                self.install(zip, sig: sig)
            }
        }
    }

    @objc func checkNow() { checkForUpdate(install: false, manual: true) }
    @objc func updateNow() { download() }

    func setUpdateState(_ s: String?) {
        updateState = s
        let u = updateText(latest, state: s)
        updateLabel.stringValue = u.text
        updateNowButton.isHidden = !u.canUpdate
        checkButton.isEnabled = s != "Checking…" && s != "Downloading…"
        if s != "Checking…" { updateStatus.stringValue = s ?? "" }  // the update window's
        updateButtons.forEach { $0.isEnabled = s != "Downloading…" }
    }

    func install(_ zip: Data, sig: Data) {
        guard verified(zip, sig: sig) else {
            setUpdateState("Failed its signature check")
            return show("an update failed its signature check and was skipped", dim: true)
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("psst-update-\(UUID().uuidString)")
        let new = dir.appendingPathComponent("Psst.app")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try zip.write(to: dir.appendingPathComponent("Psst.zip"))
            let unzip = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-x", "-k", dir.path + "/Psst.zip", dir.path])
            unzip.waitUntilExit()
            let v = Bundle(url: new)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            guard isNewer(v, than: appVersion) else { return }  // never downgrade
            _ = try fm.replaceItemAt(Bundle.main.bundleURL, withItemAt: new)
            show("updated to \(v), restarting…", dim: true)
        } catch {
            setUpdateState("Couldn't install")
            return show("update couldn't install: \(error.localizedDescription)", dim: true)
        }
        _ = try? Process.run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { NSApp.terminate(nil) }
    }
}
